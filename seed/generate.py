#!/usr/bin/env python3
"""Generator danych startowych Ofertowni.

Wynik jest deterministyczny: stałe ziarno losowania i stałe identyfikatory.
Daty są zapisane jako przesunięcia względem dnia D, w postaci "D-18T10:15" (UTC).
Usługi zamieniają je na daty przy pierwszym ładowaniu, na podstawie OFERTOWNIA_DATA_DAY.

Użycie:
    python3 seed/generate.py            # zapis do seed/out/
    python3 seed/generate.py --out DIR

Wynik:
    offers-seed.json, applications-seed.json, candidates-seed.json,
    notifications-seed.json  - części dla usług (kopiuje je seed/distribute.sh)
    expected.json            - liczby kontrolne do samosprawdzenia i atrap
"""
from __future__ import annotations

import argparse
import json
import random
import unicodedata
from collections import Counter, defaultdict
from pathlib import Path

SEED = 20261210
DAY = 1440  # minut w dobie
SOURCES = ("list", "search", "direct")
PUBLICATION_DAYS = 30
VIEW_WINDOW_DAYS = 75

rng = random.Random(SEED)


# ---------------------------------------------------------------- czas

def ts(t: int | None) -> str | None:
    """Minuty względem D 00:00 UTC -> "D-18T10:15"."""
    if t is None:
        return None
    day, minute = t // DAY, t % DAY
    return f"D{day:+d}T{minute // 60:02d}:{minute % 60:02d}"


def at(day: int, hour: int, minute: int = 0) -> int:
    return day * DAY + hour * 60 + minute


def random_time_on(day: int, earliest: int | None = None) -> int:
    """Losowa chwila danego dnia między 7:00 a 22:59, nie wcześniej niż earliest."""
    lo = at(day, 7)
    hi = at(day, 22, 59)
    if earliest is not None:
        lo = max(lo, earliest + 1)
    if lo > hi:
        lo = hi
    return rng.randint(lo, hi)


def random_time_between(start: int, end: int) -> int:
    """Losowa chwila w godzinach 7-23 w przedziale (start, end]."""
    for _ in range(200):
        day = rng.randint(start // DAY, end // DAY)
        t = random_time_on(day)
        if start < t <= end:
            return t
    return min(end, start + 1)


# ---------------------------------------------------------------- słowniki

FIRST_F = ["Anna", "Maria", "Katarzyna", "Małgorzata", "Agnieszka", "Barbara", "Ewa",
           "Magdalena", "Joanna", "Aleksandra", "Monika", "Zofia", "Natalia", "Karolina",
           "Julia", "Marta", "Dorota", "Paulina", "Weronika", "Alicja", "Iwona", "Justyna",
           "Beata", "Patrycja", "Hanna", "Oliwia", "Emilia", "Kinga", "Sylwia", "Renata"]
FIRST_M = ["Piotr", "Krzysztof", "Tomasz", "Paweł", "Michał", "Marcin", "Jakub", "Adam",
           "Łukasz", "Mateusz", "Kamil", "Bartosz", "Wojciech", "Rafał", "Grzegorz", "Dawid",
           "Filip", "Maciej", "Sebastian", "Damian", "Artur", "Jan", "Antoni", "Igor",
           "Oskar", "Dominik", "Hubert", "Konrad", "Robert", "Kacper"]
# (forma męska, forma żeńska)
LAST = [("Zawadzki", "Zawadzka"), ("Sobczak", "Sobczak"), ("Wróbel", "Wróbel"),
        ("Pietrzak", "Pietrzak"), ("Jabłoński", "Jabłońska"), ("Krajewski", "Krajewska"),
        ("Malinowski", "Malinowska"), ("Szczepański", "Szczepańska"), ("Głowacki", "Głowacka"),
        ("Wysocki", "Wysocka"), ("Sikora", "Sikora"), ("Baran", "Baran"), ("Urban", "Urban"),
        ("Kubiak", "Kubiak"), ("Kalinowski", "Kalinowska"), ("Michalak", "Michalak"),
        ("Adamczyk", "Adamczyk"), ("Dudek", "Dudek"), ("Zając", "Zając"), ("Wieczorek", "Wieczorek"),
        ("Jaworski", "Jaworska"), ("Wróblewski", "Wróblewska"), ("Majewski", "Majewska"),
        ("Ostrowski", "Ostrowska"), ("Tomaszewski", "Tomaszewska"), ("Pawlak", "Pawlak"),
        ("Walczak", "Walczak"), ("Stępień", "Stępień"), ("Górski", "Górska"), ("Rutkowski", "Rutkowska"),
        ("Witkowski", "Witkowska"), ("Mazurek", "Mazurek"), ("Sadowski", "Sadowska"),
        ("Bąk", "Bąk"), ("Czarnecki", "Czarnecka"), ("Laskowski", "Laskowska"),
        ("Kozłowski", "Kozłowska"), ("Lis", "Lis"), ("Jasiński", "Jasińska"), ("Nowicki", "Nowicka"),
        ("Grabowski", "Grabowska"), ("Pawłowski", "Pawłowska"), ("Wilk", "Wilk"),
        ("Borkowski", "Borkowska"), ("Chmielewski", "Chmielewska"), ("Szewczyk", "Szewczyk"),
        ("Kurek", "Kurek"), ("Leśniak", "Leśniak"), ("Bielecki", "Bielecka"), ("Cieślak", "Cieślak")]

CITIES = ["Warszawa", "Kraków", "Gdańsk", "Wrocław", "Poznań", "Łódź"]

CATEGORIES = {
    "it": ["Programista .NET", "Programistka / Programista React", "Tester oprogramowania",
           "Administrator systemów", "Analityk biznesowy IT", "Specjalista wsparcia IT"],
    "sprzedaz": ["Przedstawiciel handlowy", "Doradca klienta w salonie", "Specjalista ds. sprzedaży B2B",
                 "Kierownik sklepu"],
    "obsluga-klienta": ["Specjalista ds. obsługi klienta", "Konsultant infolinii",
                        "Koordynator reklamacji"],
    "logistyka": ["Kurier", "Magazynier z uprawnieniami UDT", "Kierowca kat. C", "Dyspozytor transportu"],
    "finanse": ["Księgowa / Księgowy", "Specjalista ds. płac", "Analityk finansowy", "Kontroler finansowy"],
    "marketing": ["Specjalista ds. marketingu internetowego", "Młodszy grafik", "Copywriter",
                  "Specjalista ds. mediów społecznościowych"],
    "administracja": ["Asystent biura", "Recepcjonista", "Specjalista ds. administracji"],
}

SKILLS = {
    "it": ["C#", ".NET", "SQL", "React", "TypeScript", "Docker", "testy automatyczne", "Git"],
    "sprzedaz": ["negocjacje", "CRM", "prawo jazdy kat. B", "obsługa kasy", "sprzedaż B2B"],
    "obsluga-klienta": ["obsługa klienta", "język angielski", "pakiet biurowy", "komunikacja"],
    "logistyka": ["prawo jazdy kat. C", "uprawnienia UDT", "obsługa skanera", "planowanie tras"],
    "finanse": ["Excel", "księgowość", "rozliczenia płac", "analiza danych", "raportowanie"],
    "marketing": ["Figma", "copywriting", "kampanie reklamowe", "analityka internetowa"],
    "administracja": ["pakiet biurowy", "obieg dokumentów", "język angielski", "organizacja pracy"],
}

CATEGORY_LABELS = {"it": "IT", "sprzedaz": "sprzedaż", "obsluga-klienta": "obsługa klienta",
                   "logistyka": "logistyka", "finanse": "finanse i księgowość", "marketing": "marketing",
                   "administracja": "administracja biurowa"}

EMPLOYERS = [
    (1, "Kotwica Software", "rekrutacja@kotwica-software.example.test"),
    (2, "Szybki Kurier Północ", "praca@szybki-kurier.example.test"),
    (3, "Lazurowe Biuro Rachunkowe", "kariera@lazurowe-biuro.example.test"),
    (4, "Pracownia Malwa", "rekrutacja@pracownia-malwa.example.test"),
]


def ascii_slug(text: str) -> str:
    text = text.replace("ł", "l").replace("Ł", "L")
    text = unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode()
    return "".join(ch for ch in text.lower() if ch.isalnum() or ch == "-")


def random_person():
    if rng.random() < 0.5:
        return rng.choice(FIRST_F), rng.choice(LAST)[1]
    return rng.choice(FIRST_M), rng.choice(LAST)[0]


def random_phone(with_spaces: bool = False) -> str:
    digits = str(rng.choice([5, 6, 7, 8])) + "".join(str(rng.randint(0, 9)) for _ in range(8))
    if with_spaces:
        return f"+48 {digits[0:3]} {digits[3:6]} {digits[6:9]}"
    return "+48" + digits


# ---------------------------------------------------------------- firmy i użytkownicy

def build_employers():
    employers, users = [], []
    for emp_id, name, email in EMPLOYERS:
        employers.append({"id": emp_id, "name": name, "contactEmail": email})
        for n in (1, 2):
            first, last = random_person()
            users.append({"id": emp_id * 10 + n, "employerId": emp_id, "displayName": f"{first} {last}"})
    return employers, users


# ---------------------------------------------------------------- ogłoszenia

def offer_text(category: str, title: str, city: str) -> str:
    skills = ", ".join(rng.sample(SKILLS[category], 3))
    return (f"Szukamy osoby na stanowisko: {title}. Miejsce pracy: {city}.\n\n"
            f"Wymagania: {skills}.\n\n"
            "Oferujemy umowę o pracę, wdrożenie w zespole i pakiet benefitów.")


def salary(category: str):
    base = {"it": 9000, "finanse": 7500, "sprzedaz": 5500, "marketing": 6500,
            "obsluga-klienta": 5000, "logistyka": 5200, "administracja": 4800}[category]
    lo = base + rng.randint(-5, 10) * 100
    return lo, lo + rng.randint(10, 30) * 100


def make_offer(oid, employer, title, category, city, status, pub=None, archived=None, created=None):
    smin, smax = salary(category)
    exp = pub + PUBLICATION_DAYS * DAY if pub is not None else None
    if created is None:
        created = (pub - rng.randint(1, 3) * DAY - rng.randint(0, 300)) if pub is not None else None
    return {
        "id": oid, "employerId": employer, "title": title, "description": offer_text(category, title, city),
        "city": city, "category": category, "salaryMin": smin, "salaryMax": smax, "status": status,
        "_created": created, "_pub": pub, "_exp": exp, "_archived": archived,
    }


def build_offers():
    offers = {}
    # ogłoszenia o ustalonym stanie
    offers[101] = make_offer(101, 1, "Programista .NET", "it", "Warszawa", "published", pub=at(-18, 10, 15))
    offers[102] = make_offer(102, 1, "Specjalista ds. obsługi klienta", "obsluga-klienta", "Kraków",
                             "published", pub=at(-4, 9, 40))
    offers[103] = make_offer(103, 1, "Tester oprogramowania", "it", "Gdańsk", "expired", pub=at(-40, 11, 5))
    offers[104] = make_offer(104, 1, "Analityk biznesowy IT", "it", "Warszawa", "expired", pub=at(-75, 8, 30))
    offers[105] = make_offer(105, 1, "Księgowa / Księgowy", "finanse", "Kraków", "archived",
                             pub=at(-60, 12, 0), archived=at(-5, 14, 20))
    offers[106] = make_offer(106, 1, "Młodszy grafik", "marketing", "Warszawa", "draft",
                             created=at(-3, 16, 45))
    offers[108] = make_offer(108, 2, "Kurier", "logistyka", "Gdańsk", "published", pub=at(-15, 7, 50))

    # pozostałe: firma, status
    plan = {
        107: (1, "published"), 109: (1, "expired"), 110: (1, "published"),
        111: (2, "published"), 112: (2, "expired"), 113: (2, "archived"), 114: (2, "published"),
        115: (2, "draft"), 116: (2, "published"), 117: (2, "expired"), 118: (2, "published"),
        119: (3, "published"), 120: (3, "published"), 121: (3, "archived"), 122: (3, "expired"),
        123: (3, "draft"), 124: (3, "published"), 125: (3, "expired"), 126: (3, "published"),
        127: (3, "archived"), 128: (3, "draft"), 129: (3, "published"),
        130: (4, "published"), 131: (4, "published"), 132: (4, "expired"), 133: (4, "archived"),
        134: (4, "draft"), 135: (4, "published"), 136: (4, "expired"), 137: (4, "published"),
        138: (4, "archived"), 139: (4, "draft"), 140: (4, "published"),
    }
    employer_categories = {1: ["it", "marketing", "finanse"], 2: ["logistyka", "obsluga-klienta", "sprzedaz"],
                           3: ["finanse", "administracja"], 4: ["marketing", "sprzedaz", "administracja"]}
    for oid, (emp, status) in plan.items():
        category = rng.choice(employer_categories[emp])
        title = rng.choice(CATEGORIES[category])
        city = CITIES[(oid * 7) % len(CITIES)] if rng.random() < 0.5 else rng.choice(CITIES)
        if status == "published":
            # ważne co najmniej do D+12, opublikowane najpóźniej wczoraj
            pub = at(rng.randint(-18, -3), rng.randint(7, 17), rng.choice([0, 10, 20, 30, 40, 50]))
            offers[oid] = make_offer(oid, emp, title, category, city, status, pub=pub)
        elif status == "expired":
            pub = at(rng.randint(-70, -32), rng.randint(7, 17), rng.choice([0, 15, 30, 45]))
            offers[oid] = make_offer(oid, emp, title, category, city, status, pub=pub)
        elif status == "archived":
            pub = at(rng.randint(-120, -40), rng.randint(7, 17), rng.choice([0, 15, 30, 45]))
            exp = pub + PUBLICATION_DAYS * DAY
            arch = random_time_between(exp, min(exp + 20 * DAY, at(-1, 20)))
            offers[oid] = make_offer(oid, emp, title, category, city, status, pub=pub, archived=arch)
        else:
            offers[oid] = make_offer(oid, emp, title, category, city, status,
                                     created=at(rng.randint(-25, -1), rng.randint(8, 18), rng.randint(0, 59)))
    return dict(sorted(offers.items()))


# ---------------------------------------------------------------- kandydaci

def build_candidates():
    cands = {}
    spaced = set(rng.sample(range(2010, 2151), 7))
    for cid in range(2001, 2151):
        first, last = random_person()
        category = rng.choice(list(SKILLS))
        cands[cid] = {
            "id": cid, "firstName": first, "lastName": last,
            "email": f"{ascii_slug(first)}.{ascii_slug(last)}.{cid}@example.test",
            "phone": random_phone(cid in spaced) if rng.random() > 0.08 else None,
            "city": rng.choice(CITIES),
            "headline": rng.choice(CATEGORIES[category]),
            "experience": f"Pracuje w branży: {CATEGORY_LABELS[category]}, od {rng.randint(2, 12)} lat.",
            "skills": rng.sample(SKILLS[category], 3),
            "_created": at(-rng.randint(30, 400), rng.randint(7, 22), rng.randint(0, 59)),
            "_lastActivity": None, "_anonymized": None, "_category": category,
        }
    c = cands[2001]
    c.update(firstName="Karolina", lastName="Wieczorek", email="karolina.wieczorek.2001@example.test",
             phone="+48601234567", city="Warszawa", headline="Programistka .NET",
             experience="6 lat doświadczenia jako programistka .NET, w tym 2 lata w zespole płatności.",
             skills=["C#", ".NET", "SQL", "Docker"], _created=at(-220, 18, 5))
    cands[2002].update(phone="+48602345678", _created=at(-120, 19, 30))
    cands[2003].update(_created=at(-60, 20, 10))
    cands[2004].update(_created=at(-160, 9, 15))
    cands[2005].update(_created=at(-1100, 17, 0), phone="+48605111222")
    cands[2008].update(phone="+48 600 100 200", _created=at(-500, 21, 0))
    cands[2009].update(firstName="Łucja", lastName="Żółkiewska-Ćwik", email="lucja.zolkiewska-cwik.2009@example.test",
                       phone="+48609876543", city="Łódź", headline="Specjalistka ds. płac",
                       experience="Rozliczenia płac i kadry, 4 lata w biurze rachunkowym.",
                       skills=["rozliczenia płac", "Excel", "księgowość"], _created=at(-90, 10, 0))
    return cands


# ---------------------------------------------------------------- aplikacje

STAGE_PATHS = {
    "in_review": ["in_review"],
    "interview": ["in_review", "interview"],
    "offer": ["in_review", "interview", "offer"],
    "hired": ["in_review", "interview", "offer", "hired"],
}


class Apps:
    def __init__(self, offers, users):
        self.offers = offers
        self.users_by_employer = defaultdict(list)
        for u in users:
            self.users_by_employer[u["employerId"]].append(u["id"])
        self.apps = []
        self.changes = []

    def add(self, aid, offer_id, cand, source, stage, viewed, t_sub):
        offer = self.offers[offer_id]
        assert offer["_pub"] < t_sub, (aid, "aplikacja przed publikacją")
        end = min(offer["_exp"], -1)
        assert t_sub <= end, (aid, "aplikacja po wygaśnięciu albo w przyszłości")
        users = self.users_by_employer[offer["employerId"]]
        viewed_at = None
        if viewed:
            viewed_at = min(t_sub + rng.randint(30, 3 * DAY), -2)
            assert viewed_at > t_sub
        rating = None
        if viewed and stage not in ("rejected", "new") and rng.random() < 0.55:
            rating = rng.choice([3, 3, 4, 4, 4, 5, 5, 2])
        app = {"id": aid, "offerId": offer_id, "employerId": offer["employerId"], "candidateId": cand,
               "source": source, "stage": stage, "rating": rating,
               "coverLetter": cover_letter(offer["title"]), "_sub": t_sub, "_viewed": viewed_at}
        self.apps.append(app)
        # historia etapów
        if stage == "new":
            return app
        if stage == "rejected":
            path = ["rejected"] if (not viewed or rng.random() < 0.5) else ["in_review", "rejected"]
        else:
            path = STAGE_PATHS[stage]
        t = viewed_at if viewed_at is not None else t_sub
        prev = "new"
        for nxt in path:
            limit = -2
            t = min(t + rng.randint(20, 2 * DAY), limit) if t < limit else t + 1
            self.changes.append({"applicationId": aid, "fromStage": prev, "toStage": nxt,
                                 "_t": t, "changedByUserId": rng.choice(users)})
            prev = nxt
        return app


def cover_letter(title: str) -> str:
    return rng.choice([
        f"Dzień dobry, chętnie dołączę do Państwa zespołu na stanowisku {title}. Mam doświadczenie, "
        "które opisałam w profilu, i mogę zacząć od przyszłego miesiąca.",
        f"Zainteresowało mnie ogłoszenie na stanowisko {title}. W poprzedniej pracy odpowiadałem za "
        "podobny zakres obowiązków. Proszę o kontakt.",
        f"Aplikuję na stanowisko {title}. Szukam stabilnej pracy blisko domu i rozwoju w nowej branży.",
        "Dzień dobry, przesyłam zgłoszenie. Jestem dostępny od zaraz.",
        "",
    ])


def assign_sources(n, counts):
    pool = [s for s, k in counts.items() for _ in range(k)]
    assert len(pool) == n
    rng.shuffle(pool)
    return pool


def build_applications(offers, users, cands):
    A = Apps(offers, users)
    reserved = {2001, 2002, 2003, 2004, 2005}
    pool = [c for c in range(2006, 2151)]

    # --- 101: 60 aplikacji, 59 osób
    others = rng.sample(pool, 56)
    fixed = {
        30001: (2001, "list", "in_review", True, random_time_on(-17)),
        30002: (2001, "direct", "new", False, random_time_on(-3)),
        30003: (2002, "list", "new", False, random_time_on(-2)),
        30004: (2003, "search", "in_review", True, random_time_on(-8)),
    }
    rest_ids = list(range(30005, 30061))
    sources = dict(zip(rest_ids, assign_sources(56, {"list": 23, "search": 19, "direct": 14})))
    rejected_viewed = {30020, 30025, 30031, 30040, 30052}
    pub101 = offers[101]["_pub"]
    for aid in range(30001, 30061):
        if aid in fixed:
            cand, src, stage, viewed, t = fixed[aid]
        else:
            cand, src = others.pop(), sources[aid]
            if 30005 <= aid <= 30010:
                stage, viewed, t = "new", False, random_time_on(rng.randint(-15, -1))
            elif 30011 <= aid <= 30014:
                stage, viewed, t = "new", False, random_time_on(rng.randint(-17, -1))
            elif aid == 30017:
                stage, viewed, t = "rejected", False, random_time_on(rng.randint(-17, -2))
            elif aid in rejected_viewed:
                stage, viewed, t = "rejected", True, random_time_on(rng.randint(-17, -2))
            else:
                stage = rng.choice(["in_review", "in_review", "interview", "interview", "offer"])
                viewed = True
                t = random_time_on(rng.randint(-18, -3), earliest=pub101)
        A.add(aid, 101, cand, src, stage, viewed, t)

    # --- 108: 10 aplikacji, 30101 kandydata 2001
    pub108 = offers[108]["_pub"]
    cands108 = rng.sample(pool, 9)
    A.add(30101, 108, 2001, "search", "new", False, random_time_on(-6))
    for i, aid in enumerate(range(30102, 30111)):
        stage = rng.choice(["new", "in_review", "interview", "rejected"])
        viewed = stage != "new" or rng.random() < 0.3
        A.add(aid, 108, cands108[i], weighted_source(), stage, viewed,
              random_time_on(rng.randint(-15, -2), earliest=pub108))

    # --- 105: archiwalne, 20 aplikacji, 4 do przejrzenia, 30201 kandydata 2004
    window_apps(A, 105, list(range(30201, 30221)), pool, unviewed_open=4,
                first=(2004, "list", "rejected", True))
    # --- 104: wygasłe 45 dni temu, 8 aplikacji
    window_apps(A, 104, list(range(30301, 30309)), pool, unviewed_open=rng.randint(0, 2))
    # --- 103: wygasłe 10 dni temu, 15 aplikacji, 3 do przejrzenia
    window_apps(A, 103, list(range(30401, 30416)), pool, unviewed_open=3)

    # --- pozostałe ogłoszenia
    next_id = 30501
    for oid, offer in offers.items():
        if oid in (101, 102, 103, 104, 105, 106, 108) or offer["status"] == "draft":
            continue
        n = {"published": rng.randint(10, 30), "expired": rng.randint(14, 36),
             "archived": rng.randint(10, 30)}[offer["status"]]
        ids = list(range(next_id, next_id + n))
        next_id += n
        window_apps(A, oid, ids, pool, unviewed_open=None)
    assert not reserved.intersection({a["candidateId"] for a in A.apps
                                      if a["id"] not in (30001, 30002, 30003, 30004, 30101, 30201)})
    return A


def weighted_source():
    r = rng.random()
    return "list" if r < 0.5 else ("search" if r < 0.85 else "direct")


def window_apps(A, oid, ids, pool, unviewed_open, first=None):
    offer = A.offers[oid]
    start, end = offer["_pub"], min(offer["_exp"], at(-1, 22, 59))
    people = rng.sample(pool, len(ids))
    finished = offer["status"] in ("expired", "archived")
    if unviewed_open is None:
        unviewed_open = rng.randint(0, max(1, len(ids) // 6))
    open_ids = set(rng.sample(ids[1:] if first else ids, unviewed_open))
    for i, aid in enumerate(ids):
        t = random_time_between(start, end)
        if first and i == 0:
            cand, src, stage, viewed = first
        elif aid in open_ids:
            cand, src, stage, viewed = people[i], weighted_source(), "new", False
        else:
            choices = ["in_review", "interview", "offer", "rejected", "rejected"]
            if finished:
                choices += ["hired", "rejected"]
            stage = rng.choice(choices)
            cand, src, viewed = people[i], weighted_source(), True
            if stage == "rejected" and rng.random() < 0.15:
                viewed = False
        A.add(aid, oid, cand, src, stage, viewed, t)


# ---------------------------------------------------------------- wyświetlenia

def spread_views(start: int, end: int, total: int, zero_days=(), decay=0.06):
    """Rozkłada total wyświetleń na dni w (start, end], z malejącą popularnością."""
    days = [d for d in range(start // DAY, end // DAY + 1) if d not in zero_days]
    weights = [((1 - decay) ** i) * rng.uniform(0.7, 1.3) for i in range(len(days))]
    s = sum(weights)
    counts = [int(total * w / s) for w in weights]
    for i in range(total - sum(counts)):
        counts[i % len(counts)] += 1
    times = []
    for d, k in zip(days, counts):
        for _ in range(k):
            lo = max(at(d, 0), start + 1)
            hi = min(at(d, 23, 59), end)
            if lo > hi:
                lo = hi
            times.append(rng.randint(lo, hi))
    times.sort()
    return times


def build_views(offers, apps):
    views, form_views = [], []
    app_by_offer = defaultdict(list)
    for a in apps:
        app_by_offer[a["offerId"]].append(a)
    window_start = -VIEW_WINDOW_DAYS * DAY

    # 101: dokładne liczby
    o = offers[101]
    t101 = spread_views(o["_pub"], -1, 2500, zero_days={-12, -11, -6})
    src = assign_sources(2500, {"list": 1500, "search": 950, "direct": 50})
    views += [[101, ts(t), s] for t, s in zip(t101, src)]
    f101 = spread_views(o["_pub"], -1, 300, decay=0.05)
    fsrc = assign_sources(300, {"list": 140, "search": 100, "direct": 60})
    form_views += [[101, ts(t), s, None] for t, s in zip(f101, fsrc)]

    # 102: 40 wyświetleń, 5 wyświetleń formularza
    o = offers[102]
    views += [[102, ts(t), weighted_source()] for t in spread_views(o["_pub"], -1, 40)]
    form_views += [[102, ts(t), s, None] for t, s in zip(spread_views(o["_pub"], -1, 5),
                                                         ["list", "list", "search", "list", "direct"])]

    # pozostałe: proporcjonalnie do dni w oknie
    rest = [oid for oid, o in offers.items() if oid not in (101, 102) and o["_pub"] is not None]
    weights = {}
    for oid in rest:
        o = offers[oid]
        start, end = max(o["_pub"], window_start), min(o["_exp"], -1)
        days = max(0, (end - start) // DAY)
        weights[oid] = days * rng.uniform(0.6, 1.6)
    budget = 22460
    wsum = sum(weights.values())
    for oid in rest:
        o = offers[oid]
        start, end = max(o["_pub"], window_start), min(o["_exp"], -1)
        n = int(budget * weights[oid] / wsum)
        if end > start and n > 0:
            views += [[oid, ts(t), weighted_source()] for t in spread_views(start, end, n, decay=0.04)]
        # wyświetlenia formularza: co najmniej tyle w każdym źródle, ile aplikacji z tego źródła
        apps_src = Counter(a["source"] for a in app_by_offer[oid])
        for s in SOURCES:
            k = apps_src[s] * rng.randint(3, 5) + rng.randint(0, 6)
            if k and end > start:
                form_views += [[oid, ts(t), s, None] for t in spread_views(o["_pub"], min(o["_exp"], -1), k)]
    # 103: kilka wyświetleń po wygaśnięciu, z linku bezpośredniego
    o = offers[103]
    for d in (-9, -7, -4, -2):
        views.append([103, ts(random_time_on(d)), "direct"])
    views.sort(key=lambda v: (parse(v[1]), v[0]))
    form_views.sort(key=lambda v: (parse(v[1]), v[0]))
    return views, form_views


def parse(s: str) -> int:
    day, hm = s[1:].split("T")
    h, m = hm.split(":")
    return int(day) * DAY + int(h) * 60 + int(m)


# ---------------------------------------------------------------- zgody, aktywność, dziennik

def build_consents(cands, apps):
    consents, changes = {}, []

    def change(cid, ctype, granted, t):
        changes.append({"candidateId": cid, "type": ctype, "granted": granted, "_t": t})
        consents[(cid, ctype)] = {"candidateId": cid, "type": ctype, "granted": granted, "_t": t}

    first_app = {}
    for a in sorted(apps, key=lambda a: a["_sub"]):
        first_app.setdefault(a["candidateId"], a["_sub"])

    # 2001: zgoda na przyszłe rekrutacje z trzema zmianami
    change(2001, "current_recruitment", True, at(-200, 18, 30))
    change(2001, "future_recruitment", True, at(-200, 18, 31))
    change(2001, "future_recruitment", False, at(-90, 20, 12))
    change(2001, "future_recruitment", True, at(-10, 19, 3))
    # 2002: obie aktywne
    change(2002, "current_recruitment", True, at(-100, 19, 40))
    change(2002, "future_recruitment", True, at(-100, 19, 41))
    # 2003: zgoda na bieżącą rekrutację wycofana po złożeniu aplikacji
    change(2003, "current_recruitment", True, first_app[2003] - 1)
    change(2003, "current_recruitment", False, at(-2, 21, 15))
    # 2005: bez aplikacji
    change(2005, "future_recruitment", True, at(-800, 17, 30))

    special = {2001, 2002, 2003, 2005}
    for cid, c in cands.items():
        if cid in special:
            continue
        if cid in first_app:
            change(cid, "current_recruitment", True, first_app[cid] - 1)
            if rng.random() < 0.4:
                change(cid, "future_recruitment", True, first_app[cid] - 1)
        elif rng.random() < 0.3:
            change(cid, "future_recruitment", True, c["_created"] + 5)
    return consents, changes


def finish_candidates(cands, apps, changes):
    last = defaultdict(lambda: None)
    for a in apps:
        last[a["candidateId"]] = max(last[a["candidateId"]] or a["_sub"], a["_sub"])
    for ch in changes:
        last[ch["candidateId"]] = max(last[ch["candidateId"]] or ch["_t"], ch["_t"])
    for cid, c in cands.items():
        base = last[cid] if last[cid] is not None else c["_created"]
        c["_lastActivity"] = max(base, c["_created"])
        if c["_created"] > min([a["_sub"] for a in apps if a["candidateId"] == cid] or [0]):
            c["_created"] = min(a["_sub"] for a in apps if a["candidateId"] == cid) - 5 * DAY
    # 2005: nieaktywny dłużej niż okres retencji, jeszcze niezanonimizowany
    cands[2005]["_lastActivity"] = at(-760, 18, 0)
    # 2004: profil zanonimizowany 15 dni temu
    c = cands[2004]
    c["_anonymized"] = at(-15, 3, 0)
    c["_lastActivity"] = min(c["_lastActivity"], c["_anonymized"])
    c.update(firstName="Anonim", lastName="", email=None, phone=None, city=None, headline=None,
             experience=None, skills=[])


def build_notification_log(offers, apps, changes_by_candidate):
    log = []
    fixed = {30001, 30002, 30003, 30004, 30101}
    candidates_for_skip = [a for a in apps if a["id"] not in fixed and a["offerId"] not in (101, 108)]
    skipped = {a["id"] for a in rng.sample(candidates_for_skip, 6)}
    failed = {a["id"] for a in rng.sample([a for a in candidates_for_skip if a["id"] not in skipped], 2)}
    skip_withdrawals = []
    for a in apps:
        t = a["_sub"] + rng.randint(1, 2)
        if a["id"] in skipped:
            skip_withdrawals.append((a["candidateId"], a["_sub"] + 1))
            entry = {"applicationId": a["id"], "offerId": a["offerId"], "template": "application-submitted",
                     "result": "skipped", "reason": "no_consent", "_t": a["_sub"] + 2}
        elif a["id"] in failed:
            entry = {"applicationId": a["id"], "offerId": a["offerId"], "template": "application-submitted",
                     "result": "failed", "reason": "smtp_error", "_t": t}
        else:
            entry = {"applicationId": a["id"], "offerId": a["offerId"], "template": "application-submitted",
                     "result": "sent", "reason": None, "_t": t}
        log.append(entry)
    for oid, o in offers.items():
        if o["_exp"] is not None and o["_exp"] <= -1 and o["status"] in ("expired", "archived") \
                and o["_exp"] > -VIEW_WINDOW_DAYS * DAY - 30 * DAY:
            log.append({"applicationId": None, "offerId": oid, "template": "offer-expired",
                        "result": "sent", "reason": None, "_t": o["_exp"] + rng.randint(1, 50)})
    log.sort(key=lambda e: e["_t"])
    return log, skip_withdrawals


# ---------------------------------------------------------------- liczby kontrolne

def expected_numbers(offers, apps, views, form_views):
    out = {}
    for oid in offers:
        a = [x for x in apps if x["offerId"] == oid]
        v = [x for x in views if x[0] == oid]
        f = [x for x in form_views if x[0] == oid]
        daily = Counter(parse(x[1]) // DAY for x in v)
        o = offers[oid]
        until_exp = None
        if o["status"] in ("expired", "archived"):
            until_exp = sum(1 for x in v if parse(x[1]) <= o["_exp"])
        out[str(oid)] = {
            "employerId": o["employerId"], "status": o["status"],
            "applications": len(a),
            "candidates": len({x["candidateId"] for x in a}),
            "toReview": sum(1 for x in a if x["_viewed"] is None and x["stage"] != "rejected"),
            "applicationsBySource": {s: sum(1 for x in a if x["source"] == s) for s in SOURCES},
            "formViews": {"total": len(f), "bySource": {s: sum(1 for x in f if x[2] == s) for s in SOURCES}},
            "offerViews": {"total": len(v), "bySource": {s: sum(1 for x in v if x[2] == s) for s in SOURCES},
                           "untilExpiry": until_exp},
            "offerViewsDaily": {f"D{d:+d}": daily[d] for d in sorted(daily)},
            "publishedAt": ts(o["_pub"]), "expiresAt": ts(o["_exp"]),
        }
    return out


# ---------------------------------------------------------------- sprawdzenia

def check(offers, apps, cands, consents, views, form_views, expected, log):
    e = expected["101"]
    assert e["applications"] == 60 and e["candidates"] == 59 and e["toReview"] == 12, e
    assert e["applicationsBySource"] == {"list": 25, "search": 20, "direct": 15}, e
    assert e["formViews"] == {"total": 300, "bySource": {"list": 140, "search": 100, "direct": 60}}, e
    assert e["offerViews"]["bySource"] == {"list": 1500, "search": 950, "direct": 50}, e
    zero_days = [d for d in range(-18, 0) if e["offerViewsDaily"].get(f"D{d:+d}", 0) == 0]
    assert len(zero_days) >= 3, zero_days
    to_review_101 = sorted(a["id"] for a in apps if a["offerId"] == 101 and a["_viewed"] is None
                           and a["stage"] != "rejected")
    assert to_review_101 == [30002, 30003] + list(range(30005, 30015)), to_review_101
    a17 = next(a for a in apps if a["id"] == 30017)
    assert a17["stage"] == "rejected" and a17["_viewed"] is None
    assert sum(1 for a in apps if a["offerId"] == 101 and a["stage"] == "rejected") == 6
    assert expected["102"]["applications"] == 0 and expected["102"]["offerViews"]["total"] == 40
    assert expected["102"]["formViews"]["total"] == 5
    e103 = expected["103"]
    assert e103["applications"] == 15 and e103["candidates"] == 15 and e103["toReview"] == 3
    assert e103["offerViews"]["untilExpiry"] < e103["offerViews"]["total"]
    assert expected["104"]["applications"] == 8
    e105 = expected["105"]
    assert e105["applications"] == 20 and e105["candidates"] == 20 and e105["toReview"] == 4
    assert expected["106"]["applications"] == 0 and expected["106"]["offerViews"]["total"] == 0
    e108 = expected["108"]
    assert e108["applications"] == 10 and e108["employerId"] == 2
    by_id = {a["id"]: a for a in apps}
    assert by_id[30101]["candidateId"] == 2001 and by_id[30201]["candidateId"] == 2004
    assert by_id[30201]["stage"] == "rejected" and by_id[30201]["_viewed"] is not None
    assert sorted(a["id"] for a in apps if a["candidateId"] == 2001) == [30001, 30002, 30101]
    assert not any(a["candidateId"] == 2005 for a in apps)
    # reguła 30 dni i statusy
    for o in offers.values():
        if o["_pub"] is not None:
            assert o["_exp"] - o["_pub"] == PUBLICATION_DAYS * DAY
        if o["status"] == "published":
            assert o["_exp"] >= at(12, 0), o["id"]
        if o["status"] == "expired":
            assert o["_exp"] <= -1, o["id"]
        if o["status"] == "archived":
            assert o["_exp"] < o["_archived"] <= -1, o["id"]
    statuses = Counter(o["status"] for o in offers.values())
    assert all(statuses[s] >= 1 for s in ("draft", "published", "expired", "archived")), statuses
    assert {"Warszawa", "Kraków", "Gdańsk"} <= {o["city"] for o in offers.values()}
    # spójność zdarzeń
    for a in apps:
        o = offers[a["offerId"]]
        assert o["_pub"] < a["_sub"] <= min(o["_exp"], -1), a["id"]
        assert a["_viewed"] is None or a["_sub"] < a["_viewed"] < 0, a["id"]
        assert cands[a["candidateId"]]["_lastActivity"] >= a["_sub"] or a["candidateId"] == 2004, a["id"]
        assert cands[a["candidateId"]]["_created"] < a["_sub"], a["id"]
    assert 650 <= len(apps) <= 760, len(apps)
    assert 23000 <= len(views) <= 27000, len(views)
    assert 2500 <= len(form_views) <= 3600, len(form_views)
    # kandydaci o ustalonym stanie
    assert consents[(2003, "current_recruitment")]["granted"] is False
    assert consents[(2002, "current_recruitment")]["granted"] and consents[(2002, "future_recruitment")]["granted"]
    assert cands[2005]["_lastActivity"] == at(-760, 18, 0) and cands[2005]["_anonymized"] is None
    assert cands[2008]["phone"] == "+48 600 100 200"
    assert cands[2001]["phone"] and " " not in cands[2001]["phone"]
    assert cands[2004]["_anonymized"] == at(-15, 3, 0)
    for c in cands.values():
        assert c["email"] is None or c["email"].endswith("@example.test")
    # dziennik
    assert len(log) > 50 and min(e["_t"] for e in log) < -7 * DAY
    results = Counter(e["result"] for e in log)
    assert results["sent"] and results["skipped"] >= 3 and results["failed"] >= 1, results
    assert {103, 104, 105} <= {e["offerId"] for e in log if e["template"] == "offer-expired"}
    for aid in (30001, 30002, 30003, 30004):
        assert any(e["applicationId"] == aid and e["result"] == "sent" for e in log), aid


# ---------------------------------------------------------------- zapis

def strip(d: dict, times: dict) -> dict:
    out = {k: v for k, v in d.items() if not k.startswith("_")}
    for name, key in times.items():
        out[name] = ts(d[key])
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=str(Path(__file__).resolve().parent / "out"))
    args = ap.parse_args()
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)

    employers, users = build_employers()
    offers = build_offers()
    cands = build_candidates()
    A = build_applications(offers, users, cands)
    apps = sorted(A.apps, key=lambda a: a["id"])
    consents, changes = build_consents(cands, apps)
    log, skip_withdrawals = build_notification_log(offers, apps, None)
    for cid, t in skip_withdrawals:
        changes.append({"candidateId": cid, "type": "current_recruitment", "granted": False, "_t": t})
        consents[(cid, "current_recruitment")] = {"candidateId": cid, "type": "current_recruitment",
                                                   "granted": False, "_t": t}
    finish_candidates(cands, apps, changes)
    views, form_views = build_views(offers, apps)
    expected = expected_numbers(offers, apps, views, form_views)
    check(offers, apps, cands, consents, views, form_views, expected, log)

    offers_seed = {
        "format": 1,
        "employers": employers,
        "employerUsers": users,
        "offers": [strip(o, {"createdAt": "_created", "publishedAt": "_pub", "expiresAt": "_exp",
                             "archivedAt": "_archived"}) for o in offers.values()],
        "offerViews": views,
    }
    for o in offers_seed["offers"]:
        if o["createdAt"] is None:
            raise AssertionError(o["id"])
    apps_seed = {
        "format": 1,
        "applications": [strip(a, {"submittedAt": "_sub", "viewedAt": "_viewed"}) for a in apps],
        "stageChanges": [strip(c, {"changedAt": "_t"}) for c in sorted(A.changes, key=lambda c: c["_t"])],
        "formViews": form_views,
    }
    cands_seed = {
        "format": 1,
        "candidates": [strip(c, {"createdAt": "_created", "lastActivityAt": "_lastActivity",
                                 "anonymizedAt": "_anonymized"}) for c in cands.values()],
        "consents": [strip(c, {"changedAt": "_t"}) for c in
                     sorted(consents.values(), key=lambda c: (c["candidateId"], c["type"]))],
        "consentChanges": [strip(c, {"changedAt": "_t"}) for c in sorted(changes, key=lambda c: c["_t"])],
    }
    notif_seed = {
        "format": 1,
        "notificationLog": [strip(e, {"createdAt": "_t"}) for e in log],
    }
    files = {
        "offers-seed.json": offers_seed,
        "applications-seed.json": apps_seed,
        "candidates-seed.json": cands_seed,
        "notifications-seed.json": notif_seed,
        "expected.json": {"format": 1, "offers": expected},
    }
    for name, data in files.items():
        compact = name != "expected.json"
        with open(out / name, "w", encoding="utf-8") as fh:
            if compact:
                json.dump(data, fh, ensure_ascii=False, separators=(",", ":"))
            else:
                json.dump(data, fh, ensure_ascii=False, indent=2)
            fh.write("\n")
    print(f"ogłoszenia {len(offers)}, kandydaci {len(cands)}, aplikacje {len(apps)}, "
          f"wyświetlenia {len(views)}, wyświetlenia formularza {len(form_views)}, "
          f"dziennik {len(log)} -> {out}")


if __name__ == "__main__":
    main()
