"""Focused syntax and content check for the private offline P07 review page."""
import json
import subprocess
import sys
from html.parser import HTMLParser
from pathlib import Path


class Scripts(HTMLParser):
    def __init__(self):
        super().__init__()
        self.current = None
        self.scripts = []

    def handle_starttag(self, tag, attrs):
        if tag == "script":
            self.current = dict(attrs).get("type", "javascript")
            self.scripts.append([self.current, ""])

    def handle_data(self, data):
        if self.current is not None:
            self.scripts[-1][1] += data

    def handle_endtag(self, tag):
        if tag == "script":
            self.current = None


page = Path(sys.argv[1]).read_text(encoding="utf-8")
assert "connect-src 'none'" in page and "form-action 'none'" in page
scripts = Scripts()
scripts.feed(page)
assert len(scripts.scripts) == 2
data = json.loads(scripts.scripts[0][1])
assert len(data["jobs"]) == 12 and len(data["excel"]) == 41 and len(data["blocked"]) == 9
assert data["summary"]["confirmedCatalogMappings"] == 0
assert data["summary"]["excelBatchHistoricalProposal"] == 37
assert data["summary"]["excelFocusedOwnerReview"] == 4
assert all(x["ownerDecision"] is None for x in data["excel"])
result = subprocess.run(["node", "--check", "-"], input=scripts.scripts[1][1], text=True, capture_output=True)
assert result.returncode == 0, result.stderr
print("P07_TRIAGE_UI: PASS (12 families, 41 Excel cases, 9 files; no automatic decisions)")
