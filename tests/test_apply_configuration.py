import importlib.util
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "server" / "apply_koha_bridge_configuration.py"
spec = importlib.util.spec_from_file_location("apply_configuration", str(SCRIPT))
helper = importlib.util.module_from_spec(spec)
spec.loader.exec_module(helper)

LIVE = b"""<yazgfs><listen id="a" >x</listen>
<config><!-- like <!ENTITY a SYSTEM "/x"> -->
 <database>koha</database><pass>secret</pass>
 <timezone>Europe/Paris</timezone>
</config></yazgfs>"""


class ChangedFields(unittest.TestCase):
    def refused(self, proposed, reason):
        with self.assertRaises(helper.Refused) as caught:
            helper.changed_fields(LIVE, proposed)
        self.assertEqual(str(caught.exception), reason)

    def test_library_settings_may_change(self):
        proposed = LIVE.replace(b" <timezone>Europe/Paris</timezone>\n", b"").replace(
            b"</config>", b"<timezone>America/Chicago</timezone><smtp_port>25</smtp_port></config>")
        self.assertEqual(helper.changed_fields(LIVE, proposed), ["smtp_port", "timezone"])

    def test_everything_else_is_protected(self):
        for old, new in ((b"koha<", b"other<"), (b"secret<", b"secret <"),
                         (b'id="a"', b'id="b"'),
                         (b"</config>", b"<plugins_restricted>0</plugins_restricted></config>")):
            self.refused(LIVE.replace(old, new), "proposal_changes_protected_settings")

    def test_document_type_is_refused(self):
        hidden = b'<?x <!-- ?><!DOCTYPE yazgfs [<!ENTITY a "b">]><?y --> ?>'
        self.refused(hidden + LIVE, "unsupported_xml_declaration")

    def test_include_is_refused(self):
        include = b'<xi:include xmlns:xi="http://www.w3.org/2001/XInclude" href="/x"/>'
        self.refused(LIVE.replace(b"Europe/Paris", include), "external_include_in_settings")

    def test_field_list_matches_the_plugin(self):
        source = (ROOT / "import/Koha/Plugin/Pro/Koha/Import/Runtime.pm").read_text()
        listed = source.split("@XML_LIBRARY=qw(", 1)[1].split(")", 1)[0].split()
        self.assertEqual(helper.LIBRARY_FIELDS, set(listed))


if __name__ == "__main__":
    unittest.main()
