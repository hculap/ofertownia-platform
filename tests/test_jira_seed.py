"""Testy scripts/jira_seed.py: zamiana Markdown -> ADF, tryb --dry-run i rozmowa z Jirą.

Uruchomienie: python3 -m unittest discover -s tests -p 'test_*.py'
Testy nie łączą się z prawdziwą Jirą. Rozmowę z API sprawdza lokalny serwer HTTP na 127.0.0.1.
"""
from __future__ import annotations

import contextlib
import io
import json
import os
import sys
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))

import jira_seed  # noqa: E402

JIRA_DIR = ROOT / "jira"
PROJECT = jira_seed.DEFAULT_PROJECT


def key(number: int) -> str:
    return f"{PROJECT}-{number}"


def ticket_doc(number: int) -> dict:
    return jira_seed.markdown_to_adf(jira_seed.parse_ticket(JIRA_DIR / f"{key(number)}.md", PROJECT).body)


# ---------------------------------------------------------------- walidacja ADF

INLINE_MARKS = {"strong", "code", "link", "em"}
BLOCK_CHILDREN = {
    "doc": {"paragraph", "heading", "bulletList", "orderedList", "codeBlock", "blockquote", "rule"},
    "blockquote": {"paragraph", "bulletList", "orderedList", "codeBlock"},
    "bulletList": {"listItem"},
    "orderedList": {"listItem"},
    "listItem": {"paragraph", "bulletList", "orderedList", "codeBlock"},
    "paragraph": {"text"},
    "heading": {"text"},
    "codeBlock": {"text"},
}


def adf_problems(node: dict, path: str = "doc") -> list[str]:
    """Zwraca listę naruszeń reguł ADF, z których korzysta konwerter."""
    problems = []
    kind = node.get("type")
    if kind == "text":
        if not node.get("text"):
            problems.append(f"{path}: pusty węzeł tekstu")
        marks = [m["type"] for m in node.get("marks", [])]
        if any(m not in INLINE_MARKS for m in marks):
            problems.append(f"{path}: nieznane formatowanie {marks}")
        if "code" in marks and set(marks) - {"code", "link"}:
            problems.append(f"{path}: code połączone z {marks}")
        return problems
    if kind == "rule":
        return problems
    if kind not in BLOCK_CHILDREN:
        return [f"{path}: nieznany typ węzła {kind!r}"]
    children = node.get("content", [])
    if kind in ("bulletList", "orderedList", "listItem", "blockquote") and not children:
        problems.append(f"{path}: {kind} bez zawartości")
    if kind == "listItem" and children and children[0]["type"] != "paragraph":
        problems.append(f"{path}: element listy nie zaczyna się akapitem")
    if kind == "heading" and node.get("attrs", {}).get("level") not in range(1, 7):
        problems.append(f"{path}: zły poziom nagłówka")
    if kind == "codeBlock":
        for child in children:
            if child.get("marks"):
                problems.append(f"{path}: formatowanie w bloku kodu")
    for index, child in enumerate(children):
        if child.get("type") not in BLOCK_CHILDREN[kind]:
            problems.append(f"{path}/{kind}[{index}]: {child.get('type')!r} niedozwolone w {kind}")
        problems.extend(adf_problems(child, f"{path}/{child.get('type')}[{index}]"))
    return problems


def texts(node: dict, inside_code: bool = False):
    """Wszystkie teksty dokumentu jako (tekst, czy w bloku kodu)."""
    if node.get("type") == "text":
        yield node["text"], inside_code
        return
    for child in node.get("content", []):
        yield from texts(child, inside_code or node.get("type") == "codeBlock")


def find_all(node: dict, kind: str) -> list[dict]:
    found = [node] if node.get("type") == kind else []
    for child in node.get("content", []):
        found.extend(find_all(child, kind))
    return found


def plain(node: dict) -> str:
    return "".join(text for text, _ in texts(node))


# ---------------------------------------------------------------- pliki zadań

class TicketFilesTest(unittest.TestCase):
    def test_all_tickets_load_in_order(self):
        tickets = jira_seed.load_tickets(JIRA_DIR, PROJECT)
        self.assertEqual([t.key for t in tickets], [key(n) for n in range(1, 12)])
        self.assertEqual({t.key: t.parent for t in tickets if t.parent}, {key(5): key(1), key(6): key(1)})
        self.assertEqual(tickets[0].kind, "Epik")
        self.assertEqual(tickets[8].kind, "Błąd")

    def test_title_with_colon_is_kept_whole(self):
        ticket = jira_seed.parse_ticket(JIRA_DIR / f"{key(7)}.md", PROJECT)
        self.assertEqual(ticket.title, "Tryb pracy w ogłoszeniu: stacjonarna, hybrydowa, zdalna")
        self.assertTrue(ticket.body.lstrip().startswith("### Kontekst"))

    def test_every_ticket_converts_to_valid_adf_without_markdown_left(self):
        leftovers = ("`", "**", "###")
        for number in range(1, 12):
            with self.subTest(ticket=key(number)):
                doc = ticket_doc(number)
                self.assertEqual(doc["type"], "doc")
                self.assertEqual(doc["version"], 1)
                self.assertEqual(adf_problems(doc), [])
                for text, in_code in texts(doc):
                    if in_code:
                        continue
                    for token in leftovers:
                        self.assertNotIn(token, text)
                    self.assertNotRegex(text, r"^(- |\d+\. )")
                    self.assertNotEqual(text, "")

    def test_nested_lists_in_epic(self):
        doc = ticket_doc(1)
        ordered = find_all(doc, "orderedList")
        self.assertEqual(len(ordered), 1)
        self.assertEqual(len(ordered[0]["content"]), 2)
        self.assertTrue(plain(ordered[0]["content"][1]["content"][0]).startswith("Przycisk „Statystyki”"))

        tile_rule = next(item for item in find_all(doc, "listItem")
                         if plain(item["content"][0]).startswith("Kafel pokazuje"))
        nested = tile_rule["content"][1]
        self.assertEqual(nested["type"], "bulletList")
        self.assertEqual(len(nested["content"]), 3)
        self.assertTrue(plain(nested["content"][2]).startswith("ogłoszenie archiwalne"))

    def test_ordered_list_right_after_paragraph_line(self):
        blocks = ticket_doc(5)["content"]
        index = next(i for i, b in enumerate(blocks) if b["type"] == "orderedList")
        self.assertEqual(blocks[index - 1]["type"], "paragraph")
        self.assertTrue(plain(blocks[index - 1]).endswith(":"))
        self.assertEqual(blocks[index]["attrs"], {"order": 1})
        self.assertEqual(len(blocks[index]["content"]), 2)
        self.assertTrue(plain(blocks[index]["content"][0]).startswith("Podsumowanie dla kafli"))

    def test_code_block_in_bug_report_keeps_three_plain_lines(self):
        blocks = find_all(ticket_doc(9), "codeBlock")
        self.assertEqual(len(blocks), 1)
        self.assertNotIn("attrs", blocks[0])
        [text] = blocks[0]["content"]
        self.assertNotIn("marks", text)
        lines = text["text"].split("\n")
        self.assertEqual(len(lines), 3)
        self.assertTrue(lines[1].endswith("Validation failed: field=phone rule=PhoneFormat"))

    def test_bug_report_matches_expected_document(self):
        expected = json.loads((ROOT / "tests/expected/jira-9-description.json").read_text(encoding="utf-8"))
        self.assertEqual(ticket_doc(9), expected)

    def test_inline_code_inside_text(self):
        paragraph = ticket_doc(1)["content"][-1]
        code = [t["text"] for t in paragraph["content"] if t.get("marks") == [{"type": "code"}]]
        self.assertEqual(code, ["contracts/provided/", "contracts/consumed/"])


class InlineTest(unittest.TestCase):
    def inline(self, text):
        return jira_seed.markdown_to_adf(text)["content"][0]["content"]

    def test_bold_and_code(self):
        nodes = self.inline("a **mocno `kod` dalej** b")
        self.assertEqual(nodes, [
            {"type": "text", "text": "a "},
            {"type": "text", "text": "mocno ", "marks": [{"type": "strong"}]},
            {"type": "text", "text": "kod", "marks": [{"type": "code"}]},
            {"type": "text", "text": " dalej", "marks": [{"type": "strong"}]},
            {"type": "text", "text": " b"},
        ])

    def test_unclosed_markers_stay_literal(self):
        self.assertEqual(self.inline("2 ** 3 i `x"), [{"type": "text", "text": "2 ** 3 i `x"}])

    def test_escaped_characters(self):
        self.assertEqual(self.inline(r"\*\*nie\*\* \`kod\`"), [{"type": "text", "text": "**nie** `kod`"}])

    def test_double_backtick_code_span(self):
        self.assertEqual(self.inline("``a ` b``"), [{"type": "text", "text": "a ` b", "marks": [{"type": "code"}]}])

    def test_link(self):
        self.assertEqual(self.inline("zob. [dokument](https://example.test/a)"), [
            {"type": "text", "text": "zob. "},
            {"type": "text", "text": "dokument", "marks": [{"type": "link", "attrs": {"href": "https://example.test/a"}}]},
        ])

    def test_soft_line_breaks_join_with_space(self):
        self.assertEqual(self.inline("pierwszy\ndrugi"), [{"type": "text", "text": "pierwszy drugi"}])


class BlockTest(unittest.TestCase):
    def test_fenced_code_with_language_and_blank_line(self):
        doc = jira_seed.markdown_to_adf("```json\n{\n\n}\n```\npo")
        self.assertEqual(doc["content"][0], {"type": "codeBlock", "attrs": {"language": "json"},
                                             "content": [{"type": "text", "text": "{\n\n}"}]})
        self.assertEqual(doc["content"][1]["type"], "paragraph")

    def test_list_types_and_start_number(self):
        doc = jira_seed.markdown_to_adf("3. trzy\n4. cztery\n- inna lista")
        self.assertEqual([b["type"] for b in doc["content"]], ["orderedList", "bulletList"])
        self.assertEqual(doc["content"][0]["attrs"], {"order": 3})

    def test_bullet_list_nested_in_ordered_item(self):
        doc = jira_seed.markdown_to_adf("1. Pierwszy.\n2. Drugi:\n   - a;\n   - b.\n")
        second = doc["content"][0]["content"][1]
        self.assertEqual([c["type"] for c in second["content"]], ["paragraph", "bulletList"])
        self.assertEqual(len(second["content"][1]["content"]), 2)
        self.assertEqual(adf_problems(doc), [])

    def test_heading_ends_list(self):
        doc = jira_seed.markdown_to_adf("- a\n### Dalej\ntekst")
        self.assertEqual([b["type"] for b in doc["content"]], ["bulletList", "heading", "paragraph"])

    def test_blockquote_and_rule(self):
        doc = jira_seed.markdown_to_adf("> cytat\n> dalej\n\n---\n")
        self.assertEqual(doc["content"][0]["type"], "blockquote")
        self.assertEqual(plain(doc["content"][0]), "cytat dalej")
        self.assertEqual(doc["content"][1], {"type": "rule"})
        self.assertEqual(adf_problems(doc), [])

    def test_empty_document_is_valid(self):
        doc = jira_seed.markdown_to_adf("")
        self.assertEqual(doc["content"], [{"type": "paragraph", "content": []}])


# ---------------------------------------------------------------- tryb --dry-run

def run_main(*args: str) -> tuple[int, str, str]:
    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        code = jira_seed.main(list(args))
    return code, out.getvalue(), err.getvalue()


def no_network(*_args, **_kwargs):
    raise AssertionError("tryb --dry-run nie może łączyć się z siecią")


class DryRunTest(unittest.TestCase):
    def setUp(self):
        patcher = mock.patch.object(jira_seed, "http_open", no_network)
        patcher.start()
        self.addCleanup(patcher.stop)
        env = mock.patch.dict(os.environ, {"ATLASSIAN_SITE": "", "ATLASSIAN_EMAIL": "", "ATLASSIAN_API_TOKEN": ""})
        env.start()
        self.addCleanup(env.stop)
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)

    def test_dry_run_writes_all_requests_in_order(self):
        out = Path(self.tmp.name, "zadania.json")
        code, stdout, stderr = run_main("--dry-run", "--out", str(out))
        self.assertEqual((code, stderr), (0, ""))
        data = json.loads(out.read_text(encoding="utf-8"))
        self.assertEqual(data["project"], PROJECT)
        self.assertEqual([i["key"] for i in data["issues"]], [key(n) for n in range(1, 12)])
        for issue in data["issues"]:
            fields = issue["request"]["fields"]
            self.assertEqual(fields["project"], {"key": PROJECT})
            self.assertNotIn("issuetype", fields)
            self.assertEqual(adf_problems(fields["description"]), [])
        epic = data["issues"][0]
        self.assertEqual(epic["issueTypeRule"], {"hierarchyLevel": 1, "names": ["Epic", "Epik"]})
        self.assertEqual(data["issues"][4]["request"]["fields"]["parent"], {"key": key(1)})
        self.assertEqual(data["issues"][8]["issueTypeRule"]["names"], ["Bug", "Błąd"])

    def test_replace_description_dry_run(self):
        source = Path(self.tmp.name, "opis.md")
        source.write_text("---\nkey: x\n---\n### Nowy opis\n\n- punkt `kod`\n", encoding="utf-8")
        out = Path(self.tmp.name, "opis.json")
        code, _, stderr = run_main("--replace-description", key(9), "--file", str(source), "--dry-run", "--out", str(out))
        self.assertEqual((code, stderr), (0, ""))
        data = json.loads(out.read_text(encoding="utf-8"))
        self.assertEqual(data["key"], key(9))
        doc = data["request"]["fields"]["description"]
        self.assertEqual([b["type"] for b in doc["content"]], ["heading", "bulletList"])

    def test_missing_credentials_without_terminal(self):
        with mock.patch.object(sys.stdin, "isatty", return_value=False):
            code, _, stderr = run_main("--check")
        self.assertEqual(code, 1)
        self.assertIn("Brak danych logowania", stderr)


class SiteAndTypesTest(unittest.TestCase):
    def test_normalize_site(self):
        self.assertEqual(jira_seed.normalize_site("firma"), "https://firma.atlassian.net")
        self.assertEqual(jira_seed.normalize_site("https://firma.atlassian.net/jira/your-work"),
                         "https://firma.atlassian.net")
        with self.assertRaises(jira_seed.SeedError):
            jira_seed.normalize_site("http://firma.atlassian.net")

    def test_types_by_hierarchy_level_and_untranslated_name(self):
        types = [
            {"id": "1", "name": "Podzadanie", "untranslatedName": "Subtask", "subtask": True, "hierarchyLevel": -1},
            {"id": "2", "name": "Historia", "untranslatedName": "Story", "subtask": False, "hierarchyLevel": 0},
            {"id": "3", "name": "Zadanie", "untranslatedName": "Task", "subtask": False, "hierarchyLevel": 0},
            {"id": "4", "name": "Błąd", "untranslatedName": "Bug", "subtask": False, "hierarchyLevel": 0},
            {"id": "5", "name": "Epik", "untranslatedName": "Epic", "subtask": False, "hierarchyLevel": 1},
        ]
        chosen, notes = jira_seed.pick_issue_types(types)
        self.assertEqual({k: v["id"] for k, v in chosen.items()}, {"Epik": "5", "Zadanie": "3", "Błąd": "4"})
        self.assertEqual(notes, [])

    def test_missing_bug_type_falls_back_to_task(self):
        types = [
            {"id": "10", "name": "Task", "subtask": False, "hierarchyLevel": 0},
            {"id": "11", "name": "Feature", "subtask": False, "hierarchyLevel": 1},
        ]
        chosen, notes = jira_seed.pick_issue_types(types)
        self.assertEqual({k: v["id"] for k, v in chosen.items()}, {"Epik": "11", "Zadanie": "10", "Błąd": "10"})
        self.assertEqual(len(notes), 1)


# ---------------------------------------------------------------- lokalna atrapa Jiry

class FakeJira:
    """Minimalna atrapa REST API v3 Jiry: projekt, odczyt, zakładanie i edycja zgłoszeń."""

    def __init__(self, first_number: int = 1, existing: dict | None = None):
        self.next_number = first_number
        self.issues: dict[str, dict] = dict(existing or {})
        self.requests: list[tuple[str, str, dict | None, str]] = []
        fake = self

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *_):
                pass

            def _send(self, status, body=None):
                raw = json.dumps(body).encode() if body is not None else b""
                self.send_response(status)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(raw)))
                self.end_headers()
                self.wfile.write(raw)

            def _handle(self):
                length = int(self.headers.get("Content-Length") or 0)
                body = json.loads(self.rfile.read(length)) if length else None
                fake.requests.append((self.command, self.path, body, self.headers.get("Authorization")))
                path = self.path.split("?")[0]
                if self.command == "GET" and path == f"/rest/api/3/project/{PROJECT}":
                    return self._send(200, {"key": PROJECT, "issueTypes": [
                        {"id": "100", "name": "Zadanie", "untranslatedName": "Task", "hierarchyLevel": 0},
                        {"id": "101", "name": "Błąd", "untranslatedName": "Bug", "hierarchyLevel": 0},
                        {"id": "102", "name": "Epik", "untranslatedName": "Epic", "hierarchyLevel": 1},
                    ]})
                if path.startswith("/rest/api/3/issue/"):
                    issue_key = path.rsplit("/", 1)[1]
                    if issue_key not in fake.issues:
                        return self._send(404, {"errorMessages": ["Issue does not exist"]})
                    if self.command == "GET":
                        return self._send(200, {"key": issue_key, "fields": {"summary": fake.issues[issue_key]["summary"]}})
                    fake.issues[issue_key].update(body["fields"])
                    return self._send(204)
                if self.command == "POST" and path == "/rest/api/3/issue":
                    issue_key = f"{PROJECT}-{fake.next_number}"
                    fake.next_number += 1
                    fake.issues[issue_key] = dict(body["fields"])
                    return self._send(201, {"id": str(fake.next_number), "key": issue_key})
                return self._send(404, {"errorMessages": ["Not found"]})

            do_GET = do_POST = do_PUT = _handle

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)

    @property
    def site(self) -> str:
        return f"http://127.0.0.1:{self.server.server_address[1]}"

    def __enter__(self):
        self.thread.start()
        return self

    def __exit__(self, *_):
        self.server.shutdown()
        self.server.server_close()


class FakeJiraTest(unittest.TestCase):
    TOKEN = "tajny-token-123"

    def run_against(self, fake: FakeJira, *args: str) -> tuple[int, str, str]:
        env = {"ATLASSIAN_SITE": fake.site, "ATLASSIAN_EMAIL": "osoba@example.test", "ATLASSIAN_API_TOKEN": self.TOKEN}
        with mock.patch.dict(os.environ, env):
            return run_main(*args)

    def test_creates_issues_in_order_with_types_and_parents(self):
        with FakeJira() as fake:
            code, out, err = self.run_against(fake)
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(list(fake.issues), [key(n) for n in range(1, 12)])
        self.assertEqual(fake.issues[key(1)]["issuetype"], {"id": "102"})
        self.assertEqual(fake.issues[key(9)]["issuetype"], {"id": "101"})
        self.assertEqual(fake.issues[key(2)]["issuetype"], {"id": "100"})
        self.assertEqual(fake.issues[key(6)]["parent"], {"key": key(1)})
        self.assertEqual(fake.issues[key(9)]["description"], ticket_doc(9))
        self.assertTrue(all(auth and auth.startswith("Basic ") for *_, auth in fake.requests))
        self.assertNotIn(self.TOKEN, out + err)

    def test_second_run_skips_existing_issues(self):
        with FakeJira() as fake:
            self.run_against(fake)
            posts_before = sum(1 for r in fake.requests if r[0] == "POST")
            code, out, _ = self.run_against(fake)
            posts_after = sum(1 for r in fake.requests if r[0] == "POST")
        self.assertEqual(code, 0)
        self.assertEqual(posts_before, posts_after)
        self.assertEqual(out.count("już istnieje"), 11)

    def test_stops_when_numbering_does_not_match(self):
        with FakeJira(first_number=4) as fake:
            code, _, err = self.run_against(fake)
        self.assertEqual(code, 1)
        self.assertIn(f"nadała klucz {key(4)} zamiast {key(1)}", err)
        self.assertIn("opróżnij kosz", err)
        self.assertEqual(len(fake.issues), 1)

    def test_check_reports_missing_issues(self):
        with FakeJira(existing={key(1): {"summary": "a"}}) as fake:
            code, out, _ = self.run_against(fake, "--check")
        self.assertEqual(code, 1)
        self.assertIn(f"✔ {key(1)}", out)
        self.assertIn(f"✘ {key(2)}", out)

    def test_replace_description(self):
        with tempfile.TemporaryDirectory() as tmp, FakeJira(existing={key(9): {"summary": "a"}}) as fake:
            source = Path(tmp, "nowy.md")
            source.write_text("Nowy opis z `kodem`.\n", encoding="utf-8")
            code, out, err = self.run_against(fake, "--replace-description", key(9), "--file", str(source))
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(plain(fake.issues[key(9)]["description"]), "Nowy opis z kodem.")
        self.assertEqual(fake.requests[-1][0], "PUT")


if __name__ == "__main__":
    unittest.main()
