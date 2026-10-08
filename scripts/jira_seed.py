#!/usr/bin/env python3
"""Zakłada zadania z katalogu jira/ w projekcie Jira (REST API v3).

Użycie:
    python3 scripts/jira_seed.py                                   zakłada zadania po kolei
    python3 scripts/jira_seed.py --dry-run --out zadania.json      zapisuje żądania do pliku, bez Jiry
    python3 scripts/jira_seed.py --check                           sprawdza, czy wszystkie zadania istnieją
    python3 scripts/jira_seed.py --replace-description KLUCZ --file opis.md

Każdy plik w jira/ zaczyna się nagłówkiem:
    ---
    key: <PROJEKT>-<numer>
    typ: Epik | Zadanie | Błąd
    tytul: "Tytuł zadania"
    rodzic: <klucz epiku>        (opcjonalnie)
    ---
a dalej jest opis w Markdownie. Opis jest zamieniany na Atlassian Document Format (ADF).

Jira nadaje klucze po kolei, dlatego zadania są zakładane w kolejności numerów i skrypt sprawdza,
czy nadany klucz zgadza się z oczekiwanym. Zadania, które już istnieją z tym samym tytułem,
są pomijane, więc skrypt można uruchomić ponownie.

Dane logowania: ATLASSIAN_SITE (https://<nazwa>.atlassian.net), ATLASSIAN_EMAIL i ATLASSIAN_API_TOKEN.
Brakujące wartości skrypt pyta w terminalu. Token nie jest wypisywany ani zapisywany.

Tylko biblioteka standardowa Pythona 3.
"""
from __future__ import annotations

import argparse
import base64
import getpass
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_JIRA_DIR = REPO_ROOT / "jira"
DEFAULT_PROJECT = "OFT"
HTTP_TIMEOUT_SECONDS = 30

# typ z nagłówka pliku -> (poziom w hierarchii Jiry, nazwy typu: angielska i polska)
ISSUE_TYPES = {
    "Epik": (1, ("Epic", "Epik")),
    "Zadanie": (0, ("Task", "Zadanie")),
    "Błąd": (0, ("Bug", "Błąd")),
}

# Funkcja wysyłająca żądania HTTP; testy podmieniają ją, żeby nic nie wyszło do sieci.
http_open = urllib.request.urlopen


class SeedError(Exception):
    """Błąd z komunikatem dla użytkownika."""


class JiraError(Exception):
    def __init__(self, status: int | None, message: str):
        super().__init__(message)
        self.status = status


# ---------------------------------------------------------------- pliki zadań

@dataclass
class Ticket:
    key: str
    kind: str
    title: str
    parent: str | None
    body: str
    path: Path

    @property
    def number(self) -> int:
        return int(self.key.rsplit("-", 1)[1])


FRONT_MATTER_RE = re.compile(r"\A---[ \t]*\n(.*?)\n---[ \t]*(?:\n|\Z)", re.S)


def split_front_matter(text: str) -> tuple[dict[str, str], str]:
    """Zwraca (pola nagłówka, treść). Tekst bez nagłówka zwraca pusty słownik."""
    text = text.lstrip("﻿").replace("\r\n", "\n")
    match = FRONT_MATTER_RE.match(text)
    if not match:
        return {}, text
    fields: dict[str, str] = {}
    for line in match.group(1).split("\n"):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        name, sep, value = line.partition(":")
        if not sep or not name.strip():
            raise SeedError(f"Nieprawidłowy wiersz nagłówka: {line!r}")
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] == '"':
            value = value[1:-1].replace('\\"', '"').replace("\\\\", "\\")
        elif len(value) >= 2 and value[0] == value[-1] == "'":
            value = value[1:-1].replace("''", "'")
        fields[name.strip()] = value
    return fields, text[match.end():]


def parse_ticket(path: Path, project: str) -> Ticket:
    fields, body = split_front_matter(path.read_text(encoding="utf-8"))
    missing = [name for name in ("key", "typ", "tytul") if not fields.get(name)]
    if missing:
        raise SeedError(f"{path.name}: brak pól w nagłówku: {', '.join(missing)}")
    key = fields["key"]
    if not re.fullmatch(rf"{re.escape(project)}-[1-9][0-9]*", key):
        raise SeedError(f"{path.name}: klucz {key} nie należy do projektu {project}")
    kind = fields["typ"]
    if kind not in ISSUE_TYPES:
        raise SeedError(f"{path.name}: nieznany typ {kind!r} (dozwolone: {', '.join(ISSUE_TYPES)})")
    return Ticket(key=key, kind=kind, title=fields["tytul"], parent=fields.get("rodzic") or None,
                  body=body, path=path)


def load_tickets(jira_dir: Path, project: str) -> list[Ticket]:
    if not jira_dir.is_dir():
        raise SeedError(f"Nie ma katalogu {jira_dir}")
    tickets = sorted((parse_ticket(p, project) for p in jira_dir.glob("*.md")), key=lambda t: t.number)
    if not tickets:
        raise SeedError(f"W katalogu {jira_dir} nie ma plików .md z zadaniami")
    numbers = [t.number for t in tickets]
    if numbers != list(range(1, len(tickets) + 1)):
        raise SeedError(f"Numery zadań muszą iść po kolei od 1, a są: {numbers}")
    known: set[str] = set()
    for t in tickets:
        if t.parent and t.parent not in known:
            raise SeedError(f"{t.key}: rodzic {t.parent} musi być wcześniej na liście zadań")
        known.add(t.key)
    return tickets


# ---------------------------------------------------------------- Markdown -> ADF

FENCE_RE = re.compile(r"^ {0,3}(`{3,}|~{3,})[ \t]*([^`\s]*)[^`]*$")
HEADING_RE = re.compile(r"^ {0,3}(#{1,6})[ \t]+(.*?)(?:[ \t]+#+)?[ \t]*$")
RULE_RE = re.compile(r"^ {0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*$")
QUOTE_RE = re.compile(r"^ {0,3}>[ ]?(.*)$")
ITEM_RE = re.compile(r"^([ \t]*)(?:([-*+])|([0-9]{1,9})[.)])[ \t]+(.*)$")
CODE_SPAN_RE = re.compile(r"(`+)(.+?)(?<!`)\1(?!`)", re.S)
LINK_RE = re.compile(r"\[([^\]\n]+)\]\(([^)\s]+)\)")
ESCAPABLE = set("\\`*_{}[]()#+-.!|>~")


def markdown_to_adf(markdown: str) -> dict:
    """Zamienia Markdown (nagłówki, akapity, listy, kod, pogrubienie, linki) na dokument ADF."""
    lines = markdown.replace("\r\n", "\n").split("\n")
    content = _parse_blocks(lines)
    return {"type": "doc", "version": 1, "content": content or [_paragraph("")]}


def _indent(line: str) -> int:
    expanded = line.expandtabs(4)
    return len(expanded) - len(expanded.lstrip(" "))


def _is_fence_close(line: str, fence: str) -> bool:
    stripped = line.strip()
    return len(stripped) >= len(fence) and set(stripped) == {fence[0]}


def _starts_other_block(line: str) -> bool:
    return bool(FENCE_RE.match(line) or HEADING_RE.match(line) or RULE_RE.match(line) or QUOTE_RE.match(line))


def _parse_blocks(lines: list[str]) -> list[dict]:
    blocks: list[dict] = []
    paragraph: list[str] = []

    def flush() -> None:
        if paragraph:
            blocks.append(_paragraph(" ".join(part.strip() for part in paragraph)))
            paragraph.clear()

    i = 0
    while i < len(lines):
        line = lines[i]
        if not line.strip():
            flush()
            i += 1
            continue
        fence = FENCE_RE.match(line)
        if fence:
            flush()
            marker, language = fence.group(1), fence.group(2)
            code: list[str] = []
            i += 1
            while i < len(lines) and not _is_fence_close(lines[i], marker):
                code.append(lines[i])
                i += 1
            i += 1
            blocks.append(_code_block("\n".join(code), language))
            continue
        heading = HEADING_RE.match(line)
        if heading:
            flush()
            blocks.append({"type": "heading", "attrs": {"level": len(heading.group(1))},
                           "content": _inline(heading.group(2))})
            i += 1
            continue
        if RULE_RE.match(line):
            flush()
            blocks.append({"type": "rule"})
            i += 1
            continue
        if QUOTE_RE.match(line):
            flush()
            quoted: list[str] = []
            while i < len(lines) and QUOTE_RE.match(lines[i]):
                quoted.append(QUOTE_RE.match(lines[i]).group(1))
                i += 1
            inner = [_quote_child(node) for node in _parse_blocks(quoted) if node["type"] != "rule"]
            if inner:
                blocks.append({"type": "blockquote", "content": inner})
            continue
        if ITEM_RE.match(line):
            flush()
            lists, i = _parse_list(lines, i)
            blocks.extend(lists)
            continue
        paragraph.append(line)
        i += 1
    flush()
    return blocks


def _quote_child(node: dict) -> dict:
    # W cytacie ADF nie dopuszcza nagłówków: zostają akapitem z tą samą treścią.
    if node["type"] == "heading":
        return {"type": "paragraph", "content": node["content"]}
    return node


@dataclass
class _Item:
    indent: int
    ordered: bool
    number: int
    paragraphs: list[list[str]]


def _parse_list(lines: list[str], start: int) -> tuple[list[dict], int]:
    items: list[_Item] = []
    i = start
    while i < len(lines):
        line = lines[i]
        if not line.strip():
            j = i
            while j < len(lines) and not lines[j].strip():
                j += 1
            if j < len(lines) and ITEM_RE.match(lines[j]) and _indent(lines[j]) >= items[0].indent:
                i = j
                continue
            if j < len(lines) and _indent(lines[j]) > items[-1].indent and not ITEM_RE.match(lines[j]):
                items[-1].paragraphs.append([])
                i = j
                continue
            break
        item = ITEM_RE.match(line)
        if item:
            indent, bullet, number, text = item.groups()
            items.append(_Item(indent=_indent(line), ordered=bullet is None,
                               number=int(number) if number else 1, paragraphs=[[text]]))
        elif _indent(line) > items[-1].indent or not _starts_other_block(line):
            items[-1].paragraphs[-1].append(line)
        else:
            break
        i += 1
    return _build_lists(items, 0, len(items)), i


def _build_lists(items: list[_Item], start: int, end: int) -> list[dict]:
    lists: list[dict] = []
    i = start
    while i < end:
        base, ordered = items[i].indent, items[i].ordered
        node: dict = {"type": "orderedList" if ordered else "bulletList", "content": []}
        if ordered:
            node["attrs"] = {"order": items[i].number}
        while i < end and items[i].indent == base and items[i].ordered == ordered:
            j = i + 1
            while j < end and items[j].indent > base:
                j += 1
            content = [_paragraph(" ".join(part.strip() for part in para))
                       for para in items[i].paragraphs if para]
            content.extend(_build_lists(items, i + 1, j))
            node["content"].append({"type": "listItem", "content": content})
            i = j
        lists.append(node)
    return lists


def _paragraph(text: str) -> dict:
    return {"type": "paragraph", "content": _inline(text)}


def _code_block(text: str, language: str) -> dict:
    node: dict = {"type": "codeBlock"}
    if language:
        node["attrs"] = {"language": language}
    if text:
        node["content"] = [{"type": "text", "text": text}]
    return node


def _inline(text: str) -> list[dict]:
    nodes: list[dict] = []
    buffer: list[str] = []
    bold = False

    def add(value: str, marks: list[dict]) -> None:
        if not value:
            return
        if nodes and nodes[-1].get("marks", []) == marks:
            nodes[-1]["text"] += value
            return
        node = {"type": "text", "text": value}
        if marks:
            node["marks"] = marks
        nodes.append(node)

    def flush() -> None:
        if buffer:
            add("".join(buffer), [{"type": "strong"}] if bold else [])
            buffer.clear()

    i = 0
    while i < len(text):
        char = text[i]
        if char == "\\" and i + 1 < len(text) and text[i + 1] in ESCAPABLE:
            buffer.append(text[i + 1])
            i += 2
            continue
        if char == "`":
            span = CODE_SPAN_RE.match(text, i)
            if span:
                flush()
                code = span.group(2)
                if len(code) > 2 and code.startswith(" ") and code.endswith(" ") and code.strip():
                    code = code[1:-1]
                # W ADF formatowanie "code" łączy się tylko z linkiem, dlatego bez pogrubienia.
                add(code, [{"type": "code"}])
                i = span.end()
                continue
            run = len(text[i:]) - len(text[i:].lstrip("`"))
            buffer.append("`" * run)
            i += run
            continue
        if text.startswith("**", i) and (bold or "**" in text[i + 2:]):
            flush()
            bold = not bold
            i += 2
            continue
        if char == "[":
            link = LINK_RE.match(text, i)
            if link:
                flush()
                marks = ([{"type": "strong"}] if bold else []) + [
                    {"type": "link", "attrs": {"href": link.group(2)}}]
                add(link.group(1), marks)
                i = link.end()
                continue
        buffer.append(char)
        i += 1
    flush()
    return nodes


# ---------------------------------------------------------------- Jira

def issue_request(ticket: Ticket, project: str, issue_type_id: str | None = None) -> dict:
    fields: dict = {
        "project": {"key": project},
        "summary": ticket.title,
        "description": markdown_to_adf(ticket.body),
    }
    if issue_type_id is not None:
        fields["issuetype"] = {"id": issue_type_id}
    if ticket.parent:
        fields["parent"] = {"key": ticket.parent}
    return {"fields": fields}


def _describe_error(raw: bytes) -> str:
    try:
        data = json.loads(raw.decode("utf-8"))
    except (ValueError, UnicodeDecodeError):
        return raw.decode("utf-8", "replace").strip()[:300]
    parts = list(data.get("errorMessages") or [])
    parts += [f"{field}: {message}" for field, message in (data.get("errors") or {}).items()]
    return "; ".join(parts) or json.dumps(data, ensure_ascii=False)[:300]


class JiraClient:
    def __init__(self, site: str, email: str, token: str):
        self.site = site
        self._auth = "Basic " + base64.b64encode(f"{email}:{token}".encode("utf-8")).decode("ascii")

    def request(self, method: str, path: str, body: dict | None = None) -> tuple[int, object]:
        """Zwraca (status, dane) dla odpowiedzi 2xx i 404, a dla innych błędów rzuca JiraError."""
        data = json.dumps(body, ensure_ascii=False).encode("utf-8") if body is not None else None
        for attempt in range(5):
            req = urllib.request.Request(self.site + path, data=data, method=method, headers={
                "Authorization": self._auth,
                "Accept": "application/json",
                "Content-Type": "application/json",
                "User-Agent": "ofertownia-jira-seed",
            })
            try:
                with http_open(req, timeout=HTTP_TIMEOUT_SECONDS) as response:
                    raw = response.read()
                    return response.status, (json.loads(raw.decode("utf-8")) if raw.strip() else None)
            except urllib.error.HTTPError as error:
                raw = error.read()
                if error.code == 429 and attempt < 4:
                    retry_after = error.headers.get("Retry-After") or "5"
                    time.sleep(min(int(retry_after) if retry_after.isdigit() else 5, 30))
                    continue
                if error.code == 404:
                    return 404, None
                if error.code in (401, 403):
                    raise JiraError(error.code, f"Jira odrzuciła dane logowania albo brak uprawnień (HTTP {error.code}). "
                                                f"Sprawdź adres, e-mail i token API. {_describe_error(raw)}".strip())
                raise JiraError(error.code, f"HTTP {error.code} dla {method} {path}: {_describe_error(raw)}")
            except urllib.error.URLError as error:
                raise JiraError(None, f"Nie udało się połączyć z {self.site}: {error.reason}")
        raise JiraError(429, "Jira odrzuca żądania z powodu limitu. Spróbuj za kilka minut.")


def pick_issue_types(project_types: list[dict]) -> tuple[dict[str, dict], list[str]]:
    """Dobiera typ zgłoszenia dla Epik/Zadanie/Błąd. Zwraca (typ -> opis typu z Jiry, uwagi)."""
    usable = [t for t in project_types if not t.get("subtask")]

    def named(t: dict, names: tuple[str, ...]) -> bool:
        return t.get("untranslatedName") in names or t.get("name") in names

    chosen: dict[str, dict] = {}
    notes: list[str] = []
    for kind, (level, names) in ISSUE_TYPES.items():
        at_level = [t for t in usable if t.get("hierarchyLevel") == level]
        match = next((t for t in at_level if named(t, names)), None)
        if match is None:
            match = next((t for t in usable if named(t, names)), None)
        if match is None and kind == "Epik" and at_level:
            match = at_level[0]
        if match is None and kind == "Zadanie":
            bug_names = ISSUE_TYPES["Błąd"][1]
            match = next((t for t in at_level if not named(t, bug_names)), None)
        if match is not None:
            chosen[kind] = match
    if "Błąd" not in chosen and "Zadanie" in chosen:
        chosen["Błąd"] = chosen["Zadanie"]
        notes.append(f"Projekt nie ma typu Bug/Błąd: błędy zostaną założone jako {chosen['Zadanie'].get('name')}.")
    return chosen, notes


RESET_HELP = (
    "Numeracja w projekcie {project} nie zgadza się z plikami zadań (projekt miał już wcześniej zadania).\n"
    "Usuń projekt {project} w Jirze, opróżnij kosz (Ustawienia → Projekty → Kosz), załóż projekt {project}\n"
    "jeszcze raz i uruchom ten skrypt ponownie."
)


def create_issues(client: JiraClient, tickets: list[Ticket], project: str) -> None:
    status, data = client.request("GET", f"/rest/api/3/project/{urllib.parse.quote(project)}")
    if status == 404 or not isinstance(data, dict):
        raise SeedError(f"Nie ma projektu {project} albo konto nie ma do niego dostępu. "
                        f"Załóż w Jirze projekt o kluczu {project} i uruchom skrypt ponownie.")
    chosen, notes = pick_issue_types(data.get("issueTypes") or [])
    for note in notes:
        print(note)
    missing = sorted({t.kind for t in tickets} - set(chosen))
    if missing:
        names = ", ".join(t.get("name", "?") for t in data.get("issueTypes") or [])
        raise SeedError(f"W projekcie {project} brakuje typów zgłoszeń: {', '.join(missing)} (dostępne: {names}).")

    for ticket in tickets:
        status, existing = client.request("GET", f"/rest/api/3/issue/{ticket.key}?fields=summary")
        if status == 200 and isinstance(existing, dict):
            summary = (existing.get("fields") or {}).get("summary")
            if summary == ticket.title:
                print(f"{ticket.key}: już istnieje, pomijam")
                continue
            raise SeedError(f"{ticket.key} istnieje, ale ma inny tytuł: {summary!r}.\n"
                            + RESET_HELP.format(project=project))
        issue_type = chosen[ticket.kind]
        _, created = client.request("POST", "/rest/api/3/issue", issue_request(ticket, project, issue_type["id"]))
        key = created.get("key") if isinstance(created, dict) else None
        if key != ticket.key:
            raise SeedError(f"Jira nadała klucz {key} zamiast {ticket.key}.\n" + RESET_HELP.format(project=project))
        print(f"{ticket.key}: utworzono ({issue_type.get('name')}) {ticket.title}")


def check_issues(client: JiraClient, tickets: list[Ticket]) -> bool:
    all_present = True
    for ticket in tickets:
        status, data = client.request("GET", f"/rest/api/3/issue/{ticket.key}?fields=summary")
        if status == 200:
            print(f"✔ {ticket.key} {(data or {}).get('fields', {}).get('summary', '')}")
        else:
            print(f"✘ {ticket.key}: nie ma w Jirze")
            all_present = False
    return all_present


def description_request(path: Path) -> dict:
    if not path.is_file():
        raise SeedError(f"Nie ma pliku {path}")
    _, body = split_front_matter(path.read_text(encoding="utf-8"))
    if not body.strip():
        raise SeedError(f"Plik {path} nie ma treści opisu")
    return {"fields": {"description": markdown_to_adf(body)}}


def replace_description(client: JiraClient, key: str, request_body: dict) -> None:
    status, _ = client.request("PUT", f"/rest/api/3/issue/{key}", request_body)
    if status == 404:
        raise SeedError(f"Nie ma zadania {key} albo konto nie ma do niego dostępu.")
    print(f"{key}: opis zaktualizowany")


# ---------------------------------------------------------------- dane logowania

def normalize_site(site: str) -> str:
    site = site.strip()
    if "://" not in site:
        site = "https://" + site
    parts = urllib.parse.urlsplit(site)
    host = parts.hostname or ""
    if not host:
        raise SeedError(f"Nieprawidłowy adres Jiry: {site}")
    if "." not in host and host != "localhost":
        host += ".atlassian.net"
    local = host in ("localhost", "127.0.0.1")
    if parts.scheme != "https" and not local:
        raise SeedError("Adres Jiry musi zaczynać się od https://")
    port = f":{parts.port}" if parts.port else ""
    return f"{parts.scheme}://{host}{port}"


def read_credentials() -> tuple[str, str, str]:
    site = os.environ.get("ATLASSIAN_SITE", "").strip()
    email = os.environ.get("ATLASSIAN_EMAIL", "").strip()
    token = os.environ.get("ATLASSIAN_API_TOKEN", "").strip()
    if not (site and email and token) and sys.stdin.isatty():
        try:
            if not site:
                site = input("Adres Jiry (https://<nazwa>.atlassian.net): ").strip()
            if not email:
                email = input("E-mail konta Atlassian: ").strip()
            if not token:
                token = getpass.getpass("Token API Atlassian (nie będzie widoczny): ").strip()
        except EOFError:
            pass
    if not (site and email and token):
        raise SeedError("Brak danych logowania do Jiry. Ustaw ATLASSIAN_SITE, ATLASSIAN_EMAIL "
                        "i ATLASSIAN_API_TOKEN albo uruchom skrypt w terminalu.")
    return normalize_site(site), email, token


# ---------------------------------------------------------------- main

def _write_json(path: str | None, data: dict) -> None:
    text = json.dumps(data, ensure_ascii=False, indent=2) + "\n"
    if path:
        Path(path).write_text(text, encoding="utf-8")
        print(f"Zapisano {path}")
    else:
        sys.stdout.write(text)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Zakłada zadania z katalogu jira/ w projekcie Jira.")
    parser.add_argument("--dry-run", action="store_true", help="nie łączy się z Jirą, tylko zapisuje żądania")
    parser.add_argument("--out", help="plik JSON dla --dry-run (domyślnie wyjście standardowe)")
    parser.add_argument("--check", action="store_true", help="sprawdza, czy wszystkie zadania istnieją w Jirze")
    parser.add_argument("--replace-description", metavar="KLUCZ", help="podmienia opis jednego zadania")
    parser.add_argument("--file", help="plik Markdown z nowym opisem (dla --replace-description)")
    parser.add_argument("--jira-dir", default=str(DEFAULT_JIRA_DIR), help="katalog z plikami zadań")
    parser.add_argument("--project", default=DEFAULT_PROJECT, help="klucz projektu w Jirze")
    args = parser.parse_args(argv)

    if args.replace_description and not args.file:
        parser.error("--replace-description wymaga --file")
    if args.file and not args.replace_description:
        parser.error("--file działa tylko z --replace-description")
    if args.check and (args.dry_run or args.replace_description):
        parser.error("--check nie łączy się z --dry-run ani z --replace-description")
    if args.out and not args.dry_run:
        parser.error("--out działa tylko z --dry-run")

    try:
        if args.replace_description:
            request_body = description_request(Path(args.file))
            if args.dry_run:
                _write_json(args.out, {"key": args.replace_description, "request": request_body})
                return 0
            client = JiraClient(*read_credentials())
            replace_description(client, args.replace_description, request_body)
            return 0

        tickets = load_tickets(Path(args.jira_dir), args.project)
        if args.dry_run:
            issues = [{
                "key": t.key,
                "type": t.kind,
                "issueTypeRule": {"hierarchyLevel": ISSUE_TYPES[t.kind][0], "names": list(ISSUE_TYPES[t.kind][1])},
                "request": issue_request(t, args.project),
            } for t in tickets]
            _write_json(args.out, {"project": args.project, "issues": issues})
            return 0

        client = JiraClient(*read_credentials())
        if args.check:
            return 0 if check_issues(client, tickets) else 1
        create_issues(client, tickets, args.project)
        print(f"Gotowe: {len(tickets)} zadań w projekcie {args.project}.")
        return 0
    except (SeedError, JiraError) as error:
        print(f"Błąd: {error}", file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        print("Przerwano.", file=sys.stderr)
        return 130


if __name__ == "__main__":
    sys.exit(main())
