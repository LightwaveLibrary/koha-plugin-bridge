#!/usr/bin/env python3
"""Apply the library settings that a Koha Bridge import prepared.

Koha Bridge Import writes a proposed koha-conf.xml, because the Koha instance
user may not change the live one. This helper, run as root, checks the proposal
and publishes it. The proposal comes from an unprivileged user, so it is
accepted only if nothing outside LIBRARY_FIELDS differs from the live file.

  apply_koha_bridge_configuration.py INSTANCE          apply the settings
  apply_koha_bridge_configuration.py --check INSTANCE  check, change nothing
  apply_koha_bridge_configuration.py --json INSTANCE   answer for the plugin
"""
import argparse
import fcntl
import hashlib
import json
import os
import pwd
import re
import stat
import sys
import xml.etree.ElementTree as ET
from xml.parsers import expat

# Keep in step with @XML_LIBRARY in Import/Runtime.pm.
LIBRARY_FIELDS = frozenset("""timezone useldapserver ldapserver usecas
    casServerUrl casLogout cas useshibboleth shibboleth smtp_server smtp_user
    smtp_pass smtp_port smtp_ssl smtp_timeout""".split())
XINCLUDE = "{http://www.w3.org/2001/XInclude}"
BACKUPS = "/var/lib/koha-bridge"
MAX_XML = 4 * 1024 ** 2 + 65536
MAX_JSON = 1024 ** 2


class Refused(Exception):
    """The settings were not applied; the live file is unchanged."""


def sha256(raw):
    return hashlib.sha256(raw).hexdigest()


def open_directory(path):
    """Open an absolute directory path without following any symbolic link."""
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    handle = os.open("/", flags)
    for part in path.strip("/").split("/"):
        try:
            following = os.open(part, flags, dir_fd=handle)
        except OSError:
            raise Refused("directory_unavailable")
        finally:
            os.close(handle)
        handle = following
    return handle


def read_file(directory, name, limit, owner=None):
    try:
        handle = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK,
                         dir_fd=directory)
    except OSError:
        raise Refused("file_unavailable")
    with os.fdopen(handle, "rb") as stream:
        info = os.fstat(stream.fileno())
        if (not stat.S_ISREG(info.st_mode) or info.st_nlink != 1
                or (owner is not None and info.st_uid != owner)):
            raise Refused("unsafe_file")
        raw = stream.read(limit + 1)
    if len(raw) > limit:
        raise Refused("file_too_large")
    return raw, info


def read_json(directory, name, owner):
    raw, _ = read_file(directory, name, MAX_JSON, owner)
    try:
        value = json.loads(raw.decode("utf-8"))
    except ValueError:
        raise Refused("invalid_import_status")
    if not isinstance(value, dict):
        raise Refused("invalid_import_status")
    return value


def refuse_doctype(*_):
    raise Refused("unsupported_xml_declaration")


def parse(raw):
    try:
        text = raw.decode("utf-8")
        declared = re.match(r"\ufeff?<\?xml[^>]*encoding=[\"']([^\"']+)", text)
        if declared and declared.group(1).lower() not in ("utf-8", "utf8"):
            raise Refused("unsupported_encoding")
        # Ask the parser: Koha's own template mentions <!ENTITY in a comment.
        scanner = expat.ParserCreate()
        scanner.StartDoctypeDeclHandler = refuse_doctype
        scanner.Parse(raw, True)
        root = ET.fromstring(raw)
    except (ValueError, expat.ExpatError, ET.ParseError):
        raise Refused("invalid_xml")
    config = root.find("config")
    if root.tag != "yazgfs" or config is None:
        raise Refused("unexpected_configuration_layout")
    return root, config


def shape(node):
    """Compare exactly, except for the white space used to indent elements."""
    children = list(node)
    if not children:
        return (node.tag, sorted(node.attrib.items()), node.text or "", [])
    text = [(node.text or "").strip()] + [(c.tail or "").strip() for c in children]
    return (node.tag, sorted(node.attrib.items()), text,
            [shape(child) for child in children])


def split_fields(config):
    """Remove the library fields from config and return them by name."""
    fields = {}
    for child in list(config):
        if child.tag in LIBRARY_FIELDS:
            if (child.tail or "").strip():
                raise Refused("unexpected_configuration_layout")
            if any(str(n.tag).startswith(XINCLUDE) for n in child.iter()):
                raise Refused("external_include_in_settings")
            fields.setdefault(child.tag, []).append(shape(child))
            config.remove(child)
    return fields


def changed_fields(current, proposed):
    current_root, current_config = parse(current)
    proposed_root, proposed_config = parse(proposed)
    before, after = split_fields(current_config), split_fields(proposed_config)
    if shape(current_root) != shape(proposed_root):
        raise Refused("proposal_changes_protected_settings")
    return sorted(name for name in set(before) | set(after)
                  if before.get(name) != after.get(name))


def write_file(directory, name, raw, info=None):
    handle = os.open(name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                     0o600, dir_fd=directory)
    with os.fdopen(handle, "wb") as stream:
        stream.write(raw)
        if info is not None:
            os.fchown(stream.fileno(), info.st_uid, info.st_gid)
            os.fchmod(stream.fileno(), stat.S_IMODE(info.st_mode))
        stream.flush()
        os.fsync(stream.fileno())


def apply(instance, check=False):
    if not re.match(r"[A-Za-z0-9_-]+\Z", instance):
        raise Refused("invalid_instance_name")
    if os.geteuid() != 0:
        raise Refused("root_required")
    try:
        owner = pwd.getpwnam(instance + "-koha").pw_uid
    except KeyError:
        raise Refused("unknown_instance")

    store = open_directory("/var/lib/koha/%s/bridge-import" % instance)
    job = read_json(store, "status.json", owner)
    identity = job.get("id")
    if not isinstance(identity, str) or not re.match(r"[0-9a-f]{32}\Z", identity):
        raise Refused("invalid_import_status")
    configuration = job.get("configuration")
    if (job.get("state") != "completed" or not isinstance(configuration, dict)
            or configuration.get("state") not in ("prepared", "applied_restart_required")):
        raise Refused("no_prepared_settings")
    plan = read_json(store, identity + ".configuration-plan.json", owner)
    target = "/etc/koha/sites/%s/koha-conf.xml" % instance
    if (plan.get("format") != "koha-runtime-config-plan-v1"
            or plan.get("job_id") != identity or plan.get("target") != target):
        raise Refused("invalid_configuration_plan")
    proposed, _ = read_file(store, identity + ".destination-config.proposed.xml",
                            MAX_XML, owner)
    if sha256(proposed) != plan.get("proposed_sha256"):
        raise Refused("proposal_checksum_mismatch")

    # Backups hold passwords, so they stay in a directory only root can read.
    os.makedirs(BACKUPS, mode=0o700, exist_ok=True)
    backups = open_directory(BACKUPS)
    info = os.fstat(backups)
    if info.st_uid != 0 or info.st_mode & 0o077:
        raise Refused("unsafe_backup_directory")
    lock = os.open("lock", os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600,
                   dir_fd=backups)
    fcntl.flock(lock, fcntl.LOCK_EX)

    site = open_directory("/etc/koha/sites/" + instance)
    current, info = read_file(site, "koha-conf.xml", MAX_XML)
    result = {"applied": True, "instance": instance}
    if sha256(current) == plan["proposed_sha256"]:
        return dict(result, already_applied=True, fields=[])
    if sha256(current) != plan.get("original_sha256"):
        raise Refused("live_configuration_changed_since_import")
    result["fields"] = changed_fields(current, proposed)
    if check:
        return dict(result, applied=False, checked=True)

    backup = "%s-%s-koha-conf.xml" % (instance, identity)
    try:
        write_file(backups, backup, current)
    except FileExistsError:
        # Left by an earlier apply that was undone or did not finish.
        saved, _ = read_file(backups, backup, MAX_XML, 0)
        if saved != current:
            raise Refused("different_backup_exists")
    temporary = ".koha-bridge-%s.tmp" % os.urandom(16).hex()
    write_file(site, temporary, proposed, info)
    try:
        os.replace(temporary, "koha-conf.xml", src_dir_fd=site, dst_dir_fd=site)
    except OSError:
        os.unlink(temporary, dir_fd=site)
        raise
    os.fsync(site)
    return dict(result, backup=os.path.join(BACKUPS, backup))


def main():
    parser = argparse.ArgumentParser(
        description="Apply the library settings that a Koha Bridge import prepared.")
    parser.add_argument("instance", help="Koha instance name")
    parser.add_argument("--check", action="store_true",
                        help="check the settings without applying them")
    parser.add_argument("--json", action="store_true",
                        help="print the result as JSON, for the import plugin")
    options = parser.parse_args()
    try:
        result = apply(options.instance, options.check)
    except Refused as problem:
        result = {"applied": False, "error": str(problem)}
    except OSError as problem:
        result = {"applied": False, "error": "system_error_%s" % problem.errno}
    if options.json:
        print(json.dumps(result, sort_keys=True))
    elif result.get("error"):
        print("Not applied: %s. The live koha-conf.xml is unchanged." % result["error"],
              file=sys.stderr)
    elif result.get("already_applied"):
        print("These settings are already in place.")
    else:
        names = ", ".join(result["fields"]) or "none"
        if result.get("checked"):
            print("Ready to apply. Settings that would change: " + names)
        else:
            print("Applied. Settings changed: " + names)
            print("Previous file: " + result["backup"])
            print("Now run: koha-plack --restart " + options.instance)
    return 1 if result.get("error") else 0


if __name__ == "__main__":
    sys.exit(main())
