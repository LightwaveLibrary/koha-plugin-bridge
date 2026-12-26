#!/bin/sh
# Install the Koha Bridge server files for one Koha instance.
# For Koha servers installed from the Debian packages.
set -eu
umask 022

fail() { echo "install.sh: $1" >&2; exit 1; }

[ $# -eq 1 ] || fail "usage: install.sh INSTANCE"
instance=$1
case $instance in ''|*[!A-Za-z0-9_-]*) fail "invalid instance name" ;; esac
[ "$(id -u)" -eq 0 ] || fail "run this as root"
[ -f "/etc/koha/sites/$instance/koha-conf.xml" ] || fail "no Koha instance named $instance"
user="$instance-koha"
id "$user" >/dev/null 2>&1 || fail "no user named $user"
for command in python3 sudo visudo; do
    command -v "$command" >/dev/null || fail "$command is not installed"
done
here=$(cd "$(dirname "$0")" && pwd)

# Settings helper. The import plugin runs it through sudo, without arguments.
install -d -o root -g root -m 0755 /usr/local/libexec /usr/local/libexec/koha-bridge
install -o root -g root -m 0755 "$here/apply_koha_bridge_configuration.py" \
    /usr/local/libexec/koha-bridge/apply_koha_bridge_configuration.py
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
helper="/usr/local/libexec/koha-bridge-apply-runtime-$instance"
cat > "$work/helper" <<END
#!/bin/sh
exec /usr/bin/python3 -I /usr/local/libexec/koha-bridge/apply_koha_bridge_configuration.py --json -- $instance
END
install -o root -g root -m 0755 "$work/helper" "$helper"
echo "$user ALL=(root) NOPASSWD: $helper \"\"" > "$work/sudoers"
visudo -cqf "$work/sudoers" || fail "the sudo rule did not pass its check"
install -o root -g root -m 0440 "$work/sudoers" "/etc/sudoers.d/koha-bridge-$instance"

# Public progress page and imported images. The marker tells the plugin that
# the web server has been set up to serve them.
public="/var/lib/koha/$instance/bridge-status-public"
[ ! -L "$public" ] || fail "$public is a symbolic link"
[ -d "$public" ] || install -d -o "$user" -g "$user" -m 0755 "$public"
marker="$public/.bridge-assets-enabled"
if [ -L "$marker" ] || [ ! -e "$marker" ]; then
    # A rename replaces a link instead of following it.
    mv -fT "$(mktemp "$public/.marker.XXXXXXXX")" "$marker"
    chmod 0644 "$marker"
fi

# Apache configuration
install -d -o root -g root -m 0755 /etc/koha-bridge
for part in intranet assets; do
    sed "s/__INSTANCE__/$instance/g" "$here/apache-$part.conf.in" > "$work/$part"
    install -o root -g root -m 0644 "$work/$part" "/etc/koha-bridge/apache-$instance-$part.conf"
done

cat <<END
Installed for the Koha instance $instance.

Last step: add these lines to the site's Apache configuration, usually
/etc/apache2/sites-available/$instance.conf, inside <VirtualHost>. If HTTPS has
its own file, add them there too.

  Staff site:      Include /etc/koha-bridge/apache-$instance-intranet.conf
  Public catalog:  Include /etc/koha-bridge/apache-$instance-assets.conf

Then run: apachectl configtest && systemctl reload apache2
END
