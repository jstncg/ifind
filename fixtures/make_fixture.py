#!/usr/bin/env python3
"""Build a fake Messages chat.db + Contacts db + attachments with the real Messages schema (the parts iFind reads).

Usage: python3 fixtures/make_fixture.py OUT_DIR [--filler N] [--seed S]
Deterministic for a given seed. Dates are relative to "now" so date queries stay meaningful.
"""
import argparse, datetime, hashlib, json, os, plistlib, random, shutil, sqlite3, struct, subprocess, time, uuid, zipfile, zlib

APPLE_EPOCH = 978307200

ap = argparse.ArgumentParser()
ap.add_argument("out")
ap.add_argument("--filler", type=int, default=20000)
ap.add_argument("--seed", type=int, default=7)
ap.add_argument("--search", action="store_true", help="add the people, needles and texts that nearly fit, for the part \"whole\" (mac/e2e/search-queries.json)")
ap.add_argument("--people", action="store_true", help="add the people and groups whose names are hard to get right (mac/e2e/people.json)")
ap.add_argument("--media", action="store_true", help="add links with titles, real documents and photos")
ap.add_argument("--plain", action="store_true", help="with --media: add the exchanges of plain.json among 4,500 real, anonymous texts that somebody published (THIRD_PARTY.md)")
ap.add_argument("--kinds", action="store_true", help="add links with pictures, places, shared notes and albums (mac/e2e/kinds.json and the stills)")
ap.add_argument("--shapes", action="store_true", help="with --media --kinds: add photos, films, links and files that are hard to show (mac/e2e/shapes.json)")
ap.add_argument("--bubbles", action="store_true", help="add texts that say an address or a name, and photos of contacts (mac/e2e/bubbles.json and the stills)")
ap.add_argument("--ask", metavar="FILE", nargs="+", help="add the talks of these files, for Ask (fixtures/ask.json)")
args = ap.parse_args()
random.seed(args.seed)
os.makedirs(args.out, exist_ok=True)
att_dir = os.path.join(args.out, "Attachments")
os.makedirs(att_dir, exist_ok=True)
db_path = os.path.join(args.out, "chat.db")
for p in (db_path, db_path + "-wal", db_path + "-shm"):
    if os.path.exists(p):
        os.remove(p)

NOW = time.time()
DAY = 86400

db = sqlite3.connect(db_path)
db.executescript("""
CREATE TABLE handle (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, id TEXT NOT NULL, country TEXT, service TEXT NOT NULL, uncanonicalized_id TEXT, person_centric_id TEXT);
CREATE TABLE chat (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, guid TEXT UNIQUE NOT NULL, style INTEGER, state INTEGER, account_id TEXT, properties BLOB, chat_identifier TEXT, service_name TEXT, room_name TEXT, account_login TEXT, is_archived INTEGER DEFAULT 0, last_addressed_handle TEXT, display_name TEXT, group_id TEXT, original_group_id TEXT, is_filtered INTEGER DEFAULT 0, successful_query INTEGER);
CREATE TABLE message (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, guid TEXT UNIQUE NOT NULL, text TEXT, replace INTEGER DEFAULT 0, service_center TEXT, handle_id INTEGER DEFAULT 0, subject TEXT, country TEXT, attributedBody BLOB, version INTEGER DEFAULT 0, type INTEGER DEFAULT 0, service TEXT, account TEXT, account_guid TEXT, error INTEGER DEFAULT 0, date INTEGER, date_read INTEGER, date_delivered INTEGER, is_delivered INTEGER DEFAULT 0, is_finished INTEGER DEFAULT 0, is_emote INTEGER DEFAULT 0, is_from_me INTEGER DEFAULT 0, is_empty INTEGER DEFAULT 0, is_delayed INTEGER DEFAULT 0, is_auto_reply INTEGER DEFAULT 0, is_prepared INTEGER DEFAULT 0, is_read INTEGER DEFAULT 0, is_system_message INTEGER DEFAULT 0, is_sent INTEGER DEFAULT 0, has_dd_results INTEGER DEFAULT 0, cache_has_attachments INTEGER DEFAULT 0, cache_roomnames TEXT, is_audio_message INTEGER DEFAULT 0, item_type INTEGER DEFAULT 0, other_handle INTEGER DEFAULT 0, group_title TEXT, group_action_type INTEGER DEFAULT 0, associated_message_guid TEXT, associated_message_type INTEGER DEFAULT 0, balloon_bundle_id TEXT, expressive_send_style_id TEXT, payload_data BLOB, date_edited INTEGER DEFAULT 0, thread_originator_guid TEXT);
CREATE TABLE chat_handle_join (chat_id INTEGER REFERENCES chat (ROWID) ON DELETE CASCADE, handle_id INTEGER REFERENCES handle (ROWID) ON DELETE CASCADE, UNIQUE(chat_id, handle_id));
CREATE TABLE chat_message_join (chat_id INTEGER REFERENCES chat (ROWID) ON DELETE CASCADE, message_id INTEGER REFERENCES message (ROWID) ON DELETE CASCADE, message_date INTEGER DEFAULT 0, PRIMARY KEY (chat_id, message_id));
CREATE TABLE attachment (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, guid TEXT UNIQUE NOT NULL, created_date INTEGER DEFAULT 0, start_date INTEGER DEFAULT 0, filename TEXT, uti TEXT, mime_type TEXT, transfer_state INTEGER DEFAULT 0, is_outgoing INTEGER DEFAULT 0, user_info BLOB, transfer_name TEXT, total_bytes INTEGER DEFAULT 0, is_sticker INTEGER DEFAULT 0, hide_attachment INTEGER DEFAULT 0);
CREATE TABLE message_attachment_join (message_id INTEGER REFERENCES message (ROWID) ON DELETE CASCADE, attachment_id INTEGER REFERENCES attachment (ROWID) ON DELETE CASCADE, UNIQUE(message_id, attachment_id));
CREATE INDEX chat_message_join_idx_message_date_id_chat_id ON chat_message_join(chat_id, message_date, message_id);
CREATE INDEX message_idx_isRead_isFromMe_itemType ON message(is_read, is_from_me, item_type, is_finished, is_system_message, date DESC) WHERE is_read = 0 AND is_from_me = 0 AND item_type = 0 AND is_finished = 1 AND is_system_message = 0;
CREATE INDEX chat_message_join_idx_message_id_only ON chat_message_join(message_id);
CREATE INDEX message_attachment_join_idx_message_id ON message_attachment_join(message_id);
""")

PEOPLE = {
    "maya": ("Maya", "Chen", "+14165550101"),
    "alex": ("Alex", "Rivera", "+16475550102"),
    "sam": ("Sam", "Patel", "sam.patel@example.com"),
    "mom": ("Mom", "", "+14165550104"),
    "priya": ("Priya", "Shah", "+14165550105"),
    "dev": ("Dev", "Kapoor", "+16475550106"),
    "unknown": (None, None, "+14165550199"),
}
if args.search:
    PEOPLE.update({
        "liz": ("Elizabeth", "Nguyen", "+14165550110"),
        "jon": ("Jonathan", "Brooks", "+12125550120"),
        "bjorn": ("Björn", "Åkesson", "+46701740605"),
        "jose": ("José", "Álvarez", "+14165550113"),
        "samantha": ("Samantha", "Lee", "+14165550115"),
        "dental": ("", "", "+14165550114"),
        "uk": (None, None, "+447700900123"),
    })
if args.people:
    PEOPLE.update({
        "erik": ("Erik", "Lund", "+46701740605"),       # saved as 070-174 06 05
        "nora": ("Nora", "Diaz", "+12125550147"),       # saved with an extension
        "chris1": ("Chris", "Lee", "+14165550121"),     # two different people with one name
        "chris2": ("Chris", "Lee", "+14165550122"),
        "mary": ("Mary Ann", "Cole", "+14165550123"),
        "wei": ("伟", "王", "+14165550124"),
        "omar": ("Omar", "Haddad", "+14165550125"),     # phone in one account, email in another
        "omar_mail": (None, None, "omar@example.com"),
        "bank": (None, None, "urn:biz:0b0b0b0b-fake"),
        "clinic": ("", "", "+14165550126"),
        "sammy": ("Samuel", "Ortiz", "+14165550127"),   # has a nickname
    })
if args.media:
    PEOPLE.update({
        "jordan": ("Jordan", "Blake", "+14165550131"), "nina": ("Nina", "Rossi", "+14165550132"), "theo": ("Theodore", "Park", "+16475550133"),
        "lucas": ("Lucas", "Martin", "+14385550134"), "dad": ("Dad", "", "+14165550135"), "grace": ("Grace", "Kim", "+14165550136"),
        "landlord": ("Mr. Wolfe", "", "+14165550137"), "coach": ("Coach Rey", "", "+14165550138"),
    })
if args.bubbles:
    PEOPLE.update({
        "emily1": ("Emily", "Tran", "+14165550141"), "emily2": ("Emily", "Novak", "+14165550142"), "emily3": ("Emily", "Brooks", "+16475550143"), "emily4": ("Emily", "Park", "+16475550146"),
        "emily1_mail": (None, None, "emily.tran@example.com"), # her email is in another account
        "marcus": ("Marcus", "Reid", "+14165550144"), "dana": ("Dana", "Whitlock", "+14165550145"),
        "noah1": ("Noah", "Kim", "+14165550151"), "noah2": ("Noah", "Reyes", "+14165550152"), "noah3": ("Noah", "Fischer", "+14165550153"),
        "noah4": ("Noah", "Okafor", "+14165550154"), "noah5": ("Noah", "Lind", "+14165550155"), "noah6": ("Noah", "Ferrari", "+14165550156"), # the last one is only in a group
        "robin1": ("Robin", "Hale", "+14165550161"), "robin2": ("Robin", "Hale", "+14165550162"), # two people with one name
    })
ASK = {"people": {}, "groups": {}, "talks": []}
for f in args.ask or []:
    for k, v in json.load(open(f)).items():
        if k in ASK: ASK[k] = {**ASK[k], **v} if isinstance(v, dict) else ASK[k] + v
PEOPLE.update({k: tuple(p) for k, p in ASK["people"].items()})
SAVED_AS = {"erik": "070-174 06 05", "nora": "(212) 555-0147 ext 22"}
NICK = {"liz": "Liz", "jon": "JB", "alex": "Lexi"} if args.search else {"sammy": "Sammy"}
ORG = {"dental": "Queen West Dental", "clinic": "Harbour Clinic"}
handles = {}
for key, (_, _, ident) in PEOPLE.items():
    cur = db.execute("INSERT INTO handle (id, service) VALUES (?, 'iMessage')", (ident,))
    handles[key] = cur.lastrowid

chats = {}
def make_chat(key, members, name=None, service="iMessage"):
    group = len(members) > 1
    ident = f"chat{random.randint(10**8, 10**9)}" if group else PEOPLE[members[0]][2]
    cur = db.execute("INSERT INTO chat (guid, style, chat_identifier, service_name, display_name, group_id) VALUES (?, ?, ?, 'iMessage', ?, ?)",
                     (f"{service};{'+' if group else '-'};{ident}", 43 if group else 45, ident, name or "", f"GROUP-{key}" if group and key != "trio" else None))
    cid = cur.lastrowid
    for m in members:
        db.execute("INSERT INTO chat_handle_join VALUES (?, ?)", (cid, handles[m]))
    chats[key] = (cid, members)

for k in ["maya", "alex", "sam", "mom", "priya", "dev", "unknown"]:
    make_chat(k, [k])
make_chat("ski", ["maya", "alex", "sam"], "Ski Trip 🎿")
make_chat("fam", ["mom", "priya"], "")  # a group without a name: iFind names it from its members
make_chat("maya_sms", ["maya"], service="SMS")  # the same person over SMS: iFind shows one thread

if args.search:
    for k in ["liz", "jon", "bjorn", "jose", "samantha", "dental", "uk"]:
        make_chat(k, [k])
    make_chat("roommates", ["maya", "liz", "dev"], "Roommates 🏠")
    make_chat("book", ["priya", "liz", "samantha"], "Book Club 📚")
    make_chat("jonalex", ["jon", "alex"], "")

if args.people:
    for k in ["erik", "nora", "chris1", "chris2", "wei", "omar", "omar_mail", "clinic", "sammy"]:
        make_chat(k, [k])
    make_chat("bank", ["bank"], "First Harbour Bank")
    make_chat("trio", ["mary", "unknown", "clinic"], "")
    make_chat("picnic", ["maya", "dev", "nora"], "Picnic 🧺") # has its own photo

if args.media:
    for k in ["jordan", "nina", "theo", "lucas", "dad", "grace", "landlord", "coach"]:
        make_chat(k, [k])
    make_chat("trip", ["maya", "jordan", "nina"], "Japan 2026")
    make_chat("house", ["theo", "lucas"], "Housemates")
    make_chat("work", ["grace", "dev", "jordan"], "Launch crew")

if args.bubbles:
    for k in ["emily1", "emily2", "emily3", "emily4", "emily1_mail", "marcus", "dana", "noah1", "noah2", "noah3", "noah4", "noah5", "robin1"]:
        make_chat(k, [k])
    make_chat("football", ["noah1", "noah6", "noah3", "alex"], "Sunday Football ⚽️")
    make_chat("noahdana", ["noah2", "dana"], "")
    make_chat("cottage", ["marcus", "noah1", "sam"], "Cottage 2026")
    make_chat("garden", ["robin2", "dana"], "Garden club")
    make_chat("party", ["maya", "priya"], "For Noahs party") # none of them is in it
for k in ASK["people"]:
    make_chat(k, [k])
for k, g in ASK["groups"].items():
    make_chat(k, g["members"], g["name"])

def png(path, rgb, w=64, h=48):
    write_png(path, b"".join(b"\x00" + bytes(rgb) * w for _ in range(h)), w, h, 2)

def portrait(path, skin, back, w=160):
    """A made-up person: a head and shoulders on a colour. back None leaves the background clear. Or a square of a photo: its name, and (left, top, side)."""
    if isinstance(skin, str):
        (left, top, side), photo = back, os.path.join(os.path.dirname(os.path.abspath(__file__)), "photos", skin)
        subprocess.run(["sips", "-s", "format", "png", "-c", str(side), str(side), "--cropOffset", str(top), str(left), photo, "--out", path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
        return
    raw = bytearray()
    for y in range(w):
        raw.append(0)
        for x in range(w):
            u, v = (x + .5) / w - .5, (y + .5) / w
            person = u * u + (v - .4) ** 2 < .036 or (u / .36) ** 2 + ((v - 1) / .34) ** 2 < 1
            raw += bytes((*skin, 255) if person else (*back, 255) if back else (0, 0, 0, 0))
    write_png(path, bytes(raw), w, w, 6)

def write_png(path, raw, w, h, color):
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, color, 0, 0, 0)) +
                chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))

def attributed(text):
    b = text.encode()
    n = bytes([len(b)]) if len(b) < 0x80 else b"\x81" + struct.pack("<H", len(b))
    return (b"\x04\x0bstreamtyped\x81\xe8\x03\x84\x01@\x84\x84\x84\x12NSAttributedString\x00\x84\x84\x08NSObject\x00\x85"
            b"\x92\x84\x84\x84\x08NSString\x01\x94\x84\x01+" + n + b + b"\x86\x84\x02iI\x01")

def keyed(build):
    """What NSKeyedArchiver writes. build(put, kind) returns the root; put(value) stores an object, kind(name) a class."""
    objects = ["$null"]
    def put(value):
        objects.append(value)
        return plistlib.UID(len(objects) - 1)
    def kind(name):
        return put({"$classname": name, "$classes": [name, "NSObject"]})
    root = build(put, kind)
    return plistlib.dumps({"$version": 100000, "$archiver": "NSKeyedArchiver", "$top": {"root": root}, "$objects": objects}, fmt=plistlib.FMT_BINARY)

def rich_link(url, title):
    """The payload of a link message, as Messages stores it. title: the page's title, or (title, site, description)."""
    title, site, about = title if isinstance(title, tuple) else (title, None, None)
    def build(put, kind):
        address = put({"NS.base": plistlib.UID(0), "NS.relative": put(url), "$class": kind("NSURL")})
        meta = put({"version": 1, "originalURL": address, "URL": address, "title": put(title), **({"siteName": put(site), "summary": put(about)} if site else {}), "$class": kind("LPLinkMetadata")})
        return put({"richLinkMetadata": meta, "richLinkIsPlaceholder": False, "$class": kind("RichLink")})
    return keyed(build)

seq = [0]
def msg(chat, sender, text, t, *, attach=None, body_only=False, reaction=False, unread=False, link=None, audio=False, effect=None):
    """sender: person key, or 'me'. link: the title of the page the text's URL shows."""
    seq[0] += 1
    cid, _ = chats[chat]
    from_me = sender == "me"
    date = int((t - APPLE_EPOCH) * 1e9)
    cur = db.execute(
        "INSERT INTO message (guid, text, attributedBody, handle_id, date, is_from_me, cache_has_attachments, associated_message_type, item_type, service, is_finished, is_read, balloon_bundle_id, payload_data, is_audio_message, expressive_send_style_id) VALUES (?,?,?,?,?,?,?,?,0,'iMessage',1,?,?,?,?,?)",
        (f"FAKE-{seq[0]:07d}", None if body_only else text, attributed(text) if (body_only or random.random() < 0.3) else None,
         0 if from_me else handles[sender], date, 1 if from_me else 0, 1 if attach else 0, 2000 if reaction else 0,
         0 if unread or from_me else 1, "com.apple.messages.URLBalloonProvider" if link else None, rich_link(text, link) if link else None, 1 if audio else 0, effect))
    mid = cur.lastrowid
    db.execute("INSERT INTO chat_message_join VALUES (?, ?, ?)", (cid, mid, date))
    for name, mime, rgb in attach or []:
        path = os.path.join(att_dir, f"{seq[0]}-{name}")
        if isinstance(rgb, str): # a real file
            shutil.copy(rgb, path)
        elif mime.startswith("image/"):
            png(path, rgb)
        else:
            with open(path, "wb") as f:
                f.write(b"%PDF-1.4\n% fixture\n")
        a = db.execute("INSERT INTO attachment (guid, filename, mime_type, transfer_name, total_bytes) VALUES (?,?,?,?,?)",
                       (f"ATT-{seq[0]}-{name}", path, mime, name, os.path.getsize(path)))
        db.execute("INSERT INTO message_attachment_join VALUES (?, ?)", (mid, a.lastrowid))
    return mid

# Filler: plain chit-chat with no needle words (no "food", "wifi", "password", "restaurant", "flight", "plane").
FILL = ("ok|lol|yeah|sounds good|omw|haha that's wild|can't tonight sorry|call you later|did you see that|"
        "running 10 min late|nice|love that|wait what|good luck today!|miss you|text me when you're home|"
        "that game last night tho|how was work|ugh mondays|send me the notes from class|see you at the gym|"
        "i'm so tired|we should hang this week|that's hilarious|can you call me|on the bus now|traffic is insane|"
        "happy friday|did you finish the project|my laptop died again|congrats!!|thank you so much|no worries|"
        "i'll be there in 5|what time works|tomorrow maybe|sure thing|brb|this weather though|haha yes").split("|")
keys = list(chats)
for i in range(args.filler):
    chat = random.choice(keys)
    members = chats[chat][1]
    sender = "me" if random.random() < 0.45 else random.choice(members)
    msg(chat, sender, random.choice(FILL), NOW - random.random() * 700 * DAY)
    if random.random() < 0.02:
        msg(chat, "me", "Loved “" + random.choice(FILL) + "”", NOW - random.random() * 700 * DAY, reaction=True)

# Needles: specific facts the E2E test searches for.
d = lambda days, hour=0: NOW - days * DAY + hour * 3600
msg("maya", "me", "what's the wifi at your place again?", d(40, 1))
msg("maya", "maya", "network is ChenHouse5G and the password is sunflower42", d(40, 1.02))
msg("maya", "maya", "new place is 1180 Quince St W, unit 4. buzz 0412", d(95))
msg("maya", "me", "can we do dinner friday? i booked the restaurant, Lucia at 8pm", d(12))
msg("maya", "maya", "yes!! so excited", d(12, 0.1))
msg("alex", "alex", "my flight AC 856 lands at 6:40pm, can you grab me?", d(30))
msg("alex", "me", "ya i'll be at arrivals door C", d(30, 0.2))
msg("alex", "alex", "here's the airbnb for march https://www.airbnb.com/rooms/48213377", d(60))
msg("sam", "sam", "concert tickets are in! https://www.ticketmaster.ca/event/10005F2A", d(20))
msg("sam", "sam", "the plane got delayed two hours, ugh", d(200))
msg("sam", "me", "i'm starving, want to grab a snack after class?", d(8))
msg("mom", "mom", "Happy birthday sweetie!! Love you so much ❤️", d(150))
msg("mom", "mom", "here's grandma's dumpling recipe https://www.seriouseats.com/dumplings", d(70), attach=[("dumplings.png", "image/png", (220, 180, 120))])
msg("priya", "priya", "I owe you $45 for the tickets, sending e-transfer now", d(25))
msg("dev", "dev", "notes from the meeting: ship the beta on the 15th", d(5), body_only=True)
msg("unknown", "unknown", "Your verification code is 482913", d(2))
msg("ski", "maya", "cabin link https://www.vrbo.com/1234567 — it's $184 each for 3 nights", d(45))
msg("ski", "alex", "i can drive, picking everyone up at 7am saturday", d(44))
msg("ski", "sam", "photos from the hill!", d(38), attach=[("hill1.png", "image/png", (90, 140, 220)), ("hill2.png", "image/png", (240, 240, 250))])
msg("ski", "me", "itinerary attached", d(46), attach=[("itinerary.pdf", "application/pdf", None)])
msg("fam", "priya", "photo of the new puppy 🐶", d(3), attach=[("puppy.png", "image/png", (200, 150, 90))])
msg("maya_sms", "maya", "no data here, texting from the cottage. bring the bug spray", d(33))
msg("maya", "maya", "omg look at this https://youtu.be/dQw4w9WgXcQ", d(1))

if args.search:
    # Near misses: everyday texts that share words with the needles, so ranking has to work.
    NEAR = ("the wifi is down again|forgot my password lol|what's the address|flight was fine|dinner was great|let's do dinner sometime|"
            "rent is due soon|which restaurant|that recipe was so good|the tickets are so expensive|happy birthday!!|lost my keys again|"
            "car is making a noise|parking was a nightmare|see you at the airport|the doctor said i'm fine|dentist tomorrow ugh|"
            "need to do groceries|the puppy is so cute|reading a good book|my passport is expired|can you send the link|here's a photo|"
            "running to the gym|who won the game|coffee later?|the meeting moved|project is late|movie was meh|how much was it|"
            "i owe you one|the cabin was cold|ski season soon|love this song|playlist is fire|beach day?|the apartment is tiny|"
            "🎂|😂😂|❤️|🚗💨|on my way 🚗|haha 😂").split("|")
    keys = list(chats)
    for i in range(1500):
        chat = random.choice(keys)
        msg(chat, "me" if random.random() < 0.45 else random.choice(chats[chat][1]), random.choice(NEAR), NOW - random.random() * 1500 * DAY)
    msg("dental", "dental", "Reminder: cleaning with Dr. Osei on Thursday at 2:15pm", d(6))
    msg("dental", "dental", "Your appointment is confirmed. Reply C to cancel", d(9))
    msg("liz", "liz", "netflix login is moviefan@example.com / popcorn88", d(210))
    msg("liz", "liz", "got the keys to the new apartment!! 🎉🔑", d(320))
    msg("liz", "me", "your spare key is under the blue flowerpot", d(318))
    msg("jon", "jon", "my new cell is 917 555 0188 btw", d(130))
    msg("jon", "jon", "here's the signed lease", d(400), attach=[("lease-2025.pdf", "application/pdf", None)])
    msg("jon", "me", "venmo'd you $62 for the hotel", d(128))
    msg("bjorn", "bjorn", "the conference is in Göteborg, september 14 to 17", d(100))
    msg("bjorn", "bjorn", "try the café Husaren, best cinnamon buns", d(99))
    msg("jose", "jose", "guitar lesson moved to wednesday at 6", d(15))
    msg("jose", "jose", "this is the song https://open.spotify.com/track/4uLU6hMCjMI75M1A2tKUQC", d(77))
    msg("samantha", "samantha", "babysitting saturday? the twins are asking for you", d(18))
    msg("samantha", "me", "allergic to peanuts and shellfish, just fyi", d(500))
    msg("samantha", "samantha", "vet says Biscuit needs the drops twice a day 🐕", d(64))
    msg("uk", "uk", "Your parcel arrives today between 10 and 12", d(11))
    msg("roommates", "dev", "hydro bill is $138, split three ways", d(27))
    msg("roommates", "liz", "garbage pickup is tuesday now, not friday", d(55))
    msg("roommates", "maya", "landlord's number is 647-555-0171", d(260))
    msg("roommates", "liz", "receipt for the vacuum", d(82), attach=[("vacuum-receipt.pdf", "application/pdf", None)])
    msg("book", "samantha", "next one is Pachinko, chapters 1 to 9", d(33))
    msg("book", "priya", "meeting at the library on king st, bring snacks 🍪", d(31))
    msg("jonalex", "jon", "poker night at mine, 9pm, bring quarters", d(48))
    msg("mom", "mom", "grandma's surgery went well, she is resting", d(900))
    msg("mom", "mom", "your passport renewal form is in the blue folder", d(1100))
    msg("mom", "me", "landed in lisbon safe and sound", d(1300))
    msg("maya", "maya", "明天晚上我们去吃火锅吧", d(22))
    msg("maya", "maya", "我把钥匙放在门口了", d(140))
    msg("alex", "alex", "the marathon is october 18, i signed us both up 🏃", d(240))
    msg("alex", "alex", "licence plate is ABCD 123", d(410))
    msg("priya", "priya", "engagement party photos 💍", d(170), attach=[("ring.png", "image/png", (250, 250, 210))])
    msg("dev", "dev", "github repo is https://github.example.com/dev/raytracer", d(88))
    msg("dev", "me", "monitor is a Dell U2723QE, 27 inch", d(700))
    # Every small word ("and", "the", ...) is said somewhere, so a search for it has something to find.
    SMALL = ("and then he said we can go|android phone for sale, are you in?|the thing is that i dont know which one it was|whats up"
             " with that|who is there|whom do i ask, them or her|why did he go out|how long will that take|does she have his "
             "number|did they do their part|had we known, i would come|me and my sister, mine is the red one|our turn, us two|your "
             "call|he told them again and again|send it over to me|just sent it|did you send this from home|i keep sending those by "
             "accident|she says hi|say no more|tell him i said so|he texted me about it|i will message her|messaged you|check your "
             "msg|find me something with pockets|search any drawer|show them the view|remember the milk|some of these are yours|ask "
             "anyone, there could be more|should i get it|would like to|think about it|we talked|you mentioned a mention of it|she "
             "asked if we gave it away|give him some time|i shared all of it, share yours|call me back re the thing|if so then come "
             "up into the attic|its bigger than im used to|ive seen much of it, many times|want this? she wants that, i wanted "
             "both|make it so, he made it|see, i saw it go|going, went, gone|an apple or a pear|at noon, on the dot|but be on time, "
             "it has been a while|were you am or pm, as it goes|what where when|to be or not to be|found on the shelf for you|text "
             "me|i know, i got it|r u ok|and the winner is|how are you doing|tell me everything|what is this|all good :)|landlord "
             "and i spoke|see you in december").split("|")
    for i, text in enumerate(SMALL):
        msg("unknown" if i % 3 else "dev", "me" if i % 2 else ("unknown" if i % 3 else "dev"), text, d(20 + i * 7))

if args.people:
    msg("erik", "erik", "the ferry leaves at noon", d(0.10))
    msg("nora", "nora", "sent you the floor plan", d(0.11))
    msg("chris1", "chris1", "rehearsal is at seven tonight 🎻🎉", d(0.12))
    msg("chris2", "chris2", "the plumber can come monday", d(0.13))
    msg("wei", "wei", "see you at the climbing wall", d(0.14))
    msg("omar", "omar", "the telescope arrived, we can set it up on the roof tonight if the clouds go away, bring a warm coat and the star map with the red lamp please", d(0.15))
    msg("omar_mail", "omar_mail", "here is the star chart", d(0.16))
    msg("bank", "bank", "Your new card is on its way", d(0.17))
    msg("trio", "unknown", "who has the canoe paddles?", d(0.18))
    msg("trio", "mary", "the paddles are in my shed", d(0.19))
    msg("trio", "clinic", "we are closed on sunday", d(0.195))
    msg("picnic", "dev", "bringing lemonade and the blanket", d(0.2))
    msg("sammy", "sammy", "the kayak is repaired", d(0.21), effect="com.apple.MobileSMS.expressivesend.invisibleink")
    msg("clinic", "clinic", "Your visit is on Tuesday\n9:30 in the morning\nReply C to confirm", d(0.212), effect="com.apple.messages.effect.CKConfettiEffect")
    msg("nora", "nora", "and the second page, tell me what you think of the kitchen", d(0.105), unread=True)
    msg("wei", "wei", "bring your shoes", d(0.139), unread=True)
    for i, k in enumerate(["maya", "alex", "sam", "mom", "priya", "dev", "unknown", "ski"]):
        msg(k, chats[k][1][0], "see you soon", d(0.3 + i / 50))
    # The last event in a chat is not always a plain text.
    msg("sam", "sam", "Loved “see you tomorrow”", d(0.215), reaction=True)
    msg("mom", "me", "Laughed at “see you soon”", d(0.22), reaction=True)
    msg("alex", "alex", "https://www.example.com/cabins/7", d(0.225), link="Cabin by the lake · 3 bedrooms · 2 baths")
    msg("priya", "priya", "\ufffc", d(0.23), attach=[("puppy2.png", "image/png", (200, 150, 90))])
    msg("dev", "dev", "\ufffc", d(0.235), attach=[("voice.caf", "audio/x-caf", None)], audio=True)
    msg("maya", "maya", "are you up for dinner on friday? i found a place", d(0.09), unread=True)
    # Muted: one person, and one group known only by a hash of its members and me.
    me = "+14165550100"
    db.execute("UPDATE chat SET last_addressed_handle = ?", (me,))
    trio = hashlib.sha1(",".join(sorted([PEOPLE[k][2] for k in chats["trio"][1]] + [me])).encode()).hexdigest()
    plistlib.dump({"CKDNDListKey": {PEOPLE["chris2"][2]: 64092211200.0, trio: 64092211200.0, PEOPLE["erik"][2]: 1.0}}, open(os.path.join(args.out, "com.apple.MobileSMS.CKDNDList.plist"), "wb"), fmt=plistlib.FMT_BINARY)
    path = os.path.join(att_dir, "GroupPhotoImage")
    portrait(path, (250, 214, 90), (70, 150, 110))
    db.execute("INSERT INTO attachment (guid, filename, transfer_name) VALUES ('at_0_GROUP', ?, 'GroupPhotoImage')", (path,))
    db.execute("UPDATE chat SET properties = ? WHERE ROWID = ?", (plistlib.dumps({"groupPhotoGuid": "at_0_GROUP"}, fmt=plistlib.FMT_BINARY), chats["picnic"][0]))

if args.media:
    exec(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "media.py")).read())
if args.plain:
    exec(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "plain.py")).read())

if args.ask:
    exec(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "ask.py")).read())
if args.kinds:
    exec(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "kinds.py")).read())
if args.shapes:
    exec(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "shapes.py")).read())
if args.bubbles:
    exec(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "bubbles.py")).read())

db.commit()
db.close()

# Contacts (AddressBook) fixture. Photos sit in the card (first byte 1) or in a file it names (first byte 2).
ab_dir = os.path.join(args.out, "AddressBook")
shutil.rmtree(ab_dir, ignore_errors=True)

def address_book(folder, keys, saved_as, photos):
    os.makedirs(os.path.join(folder, ".AddressBook-v22_SUPPORT/_EXTERNAL_DATA"))
    ab = sqlite3.connect(os.path.join(folder, "AddressBook-v22.abcddb"))
    ab.executescript("""
    CREATE TABLE ZABCDRECORD (Z_PK INTEGER PRIMARY KEY, ZTITLE VARCHAR, ZFIRSTNAME VARCHAR, ZMIDDLENAME VARCHAR, ZLASTNAME VARCHAR, ZSUFFIX VARCHAR,
      ZNICKNAME VARCHAR, ZORGANIZATION VARCHAR, ZLINKID VARCHAR, ZDISPLAYFLAGS INTEGER, ZTHUMBNAILIMAGEDATA BLOB, ZIMAGEDATA BLOB);
    CREATE TABLE ZABCDPHONENUMBER (Z_PK INTEGER PRIMARY KEY, ZOWNER INTEGER, ZFULLNUMBER VARCHAR);
    CREATE TABLE ZABCDEMAILADDRESS (Z_PK INTEGER PRIMARY KEY, ZOWNER INTEGER, ZADDRESS VARCHAR);
    """)
    for i, key in enumerate(keys, 1):
        first, last, ident = PEOPLE[key]
        ident = saved_as.get(key, ident)
        ab.execute("INSERT INTO ZABCDRECORD (Z_PK, ZFIRSTNAME, ZLASTNAME, ZNICKNAME, ZORGANIZATION, ZDISPLAYFLAGS) VALUES (?,?,?,?,?,?)",
                   (i, first or None, last or None, NICK.get(key), ORG.get(key), 1 if key in ORG else 0))
        if "@" in ident:
            ab.execute("INSERT INTO ZABCDEMAILADDRESS (ZOWNER, ZADDRESS) VALUES (?,?)", (i, ident))
        else:
            pretty = f"({ident[2:5]}) {ident[5:8]}-{ident[8:]}" if ident.startswith("+1") else ident
            ab.execute("INSERT INTO ZABCDPHONENUMBER (ZOWNER, ZFULLNUMBER) VALUES (?,?)", (i, pretty))
        if key in photos:
            column, external, skin, back = photos[key]
            name = str(uuid.UUID(int=random.getrandbits(128), version=4)).upper()
            path = os.path.join(folder, ".AddressBook-v22_SUPPORT/_EXTERNAL_DATA", name)
            portrait(path, skin, back)
            blob = b"\x02" + name.encode() + b"\x00" if external else b"\x01" + open(path, "rb").read()
            if not external:
                os.remove(path)
            ab.execute(f"UPDATE ZABCDRECORD SET {column} = ? WHERE Z_PK = ?", (blob, i))
    ab.commit()
    ab.close()

THUMB, FULL = "ZTHUMBNAILIMAGEDATA", "ZIMAGEDATA"
PHOTOS = {
    "maya": (THUMB, False, (240, 200, 170), (200, 80, 90)),
    "alex": (THUMB, True, (150, 100, 70), (240, 190, 70)),
    "priya": (FULL, True, (190, 140, 100), (90, 80, 170)),
    "mom": (FULL, False, (245, 215, 190), (80, 160, 150)),
    "erik": (THUMB, False, (250, 225, 205), (60, 110, 190)),
    "chris1": (THUMB, False, (225, 180, 140), (110, 150, 60)),
}
if args.bubbles:
    PHOTOS.update({"maya": (THUMB, False, "cat.jpg", (75, 110, 330)), "mom": (THUMB, False, "beach.jpg", (30, 150, 330)), "alex": (THUMB, False, "concert.jpg", (190, 40, 380)),
                   "emily1": (THUMB, False, "dog.jpg", (210, 0, 330)), "marcus": (THUMB, False, "car.jpg", (100, 30, 390)), "dev": (THUMB, False, "pizza.jpg", (90, 20, 390)), "noah1": (THUMB, False, "beach.jpg", (300, 20, 330)), "noah4": (THUMB, False, "cake.jpg", (60, 260, 360)), "noah6": (THUMB, False, "cat.jpg", (0, 0, 300)), "robin1": (THUMB, False, "dog.jpg", (0, 0, 300))})
    del PHOTOS["priya"]
address_book(ab_dir, [k for k, p in PEOPLE.items() if p[0] is not None], SAVED_AS, PHOTOS)
if args.bubbles:
    PEOPLE["emily1_mail"] = ("Emily", "Tran", "emily.tran@example.com")
    address_book(os.path.join(ab_dir, "Sources/FAKE-ACCOUNT-2"), ["emily1_mail"], {}, {})
if args.people:
    # A second account: the same Omar with only an email.
    PEOPLE["omar_mail"] = ("Omar", "Haddad", "omar@example.com")
    address_book(os.path.join(ab_dir, "Sources/FAKE-ACCOUNT"), ["omar_mail"], {}, {"omar_mail": (THUMB, True, (205, 160, 120), (170, 90, 150))})

# Photos people share in Messages (Share Name and Photo).
nick_dir = os.path.join(args.out, "NickNameCache")
shutil.rmtree(nick_dir, ignore_errors=True)
os.makedirs(nick_dir)
nn = sqlite3.connect(os.path.join(nick_dir, "handledNicknamesKeyStore.db"))
nn.execute("CREATE TABLE kvtable (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, key TEXT UNIQUE NOT NULL, value BLOB NOT NULL, value_type INTEGER, date INTEGER)")
def archive(value):
    def build(put, kind):
        cls = kind("NSDictionary")
        def store(v):
            return put({"$class": cls, "NS.keys": [store(k) for k in v], "NS.objects": [store(x) for x in v.values()]} if isinstance(v, dict) else v)
        return store(value)
    return keyed(build)
for key, sensitive, skin, back in [("dev", False, (120, 80, 60), None), ("sam", True, (255, 0, 0), (255, 0, 0)), ("mom", False, (255, 0, 0), (255, 0, 0))]:
    path = os.path.join(nick_dir, f"{key}-ad")
    portrait(path, skin, back)
    nn.execute("INSERT INTO kvtable (key, value) VALUES (?, ?)", (PEOPLE[key][2], archive({"hid": PEOPLE[key][2], "ai": {"imageFilePath": path, "imageName": f"{key}-ad", "contentIsSensitive": sensitive}})))
nn.commit()
nn.close()
print(f"fixture: {seq[0]} messages in {db_path}")
