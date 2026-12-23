"""The made-up contacts of a fixture as cards (.vcf), the way macOS hands them to an app that may use Contacts: one card for each person, also when two accounts have them.
Usage: cards.py FIXTURE_DIR > cards.vcf"""
import base64, glob, os, sqlite3, sys

root = os.path.join(sys.argv[1], "AddressBook")
people = {}  # name -> card
for path in [os.path.join(root, "AddressBook-v22.abcddb")] + sorted(glob.glob(os.path.join(root, "Sources/*/AddressBook-v22.abcddb"))):
    db = sqlite3.connect(path)
    for pk, first, last, nick, org, flags, thumb, full in db.execute("SELECT Z_PK, ZFIRSTNAME, ZLASTNAME, ZNICKNAME, ZORGANIZATION, ZDISPLAYFLAGS, ZTHUMBNAILIMAGEDATA, ZIMAGEDATA FROM ZABCDRECORD"):
        key = (first, last, nick, org) if (first, last, nick, org) not in people or people[(first, last, nick, org)]["from"] != path else (first, last, nick, org, pk)
        card = people.setdefault(key, {"from": path, "name": (first or "", last or ""), "nick": nick, "org": org, "company": (flags or 0) & 1, "photo": None, "tel": [], "mail": []})
        blob = thumb or full
        if blob and not card["photo"]:
            card["photo"] = blob[1:] if blob[0] == 1 else open(os.path.join(os.path.dirname(path), ".AddressBook-v22_SUPPORT/_EXTERNAL_DATA", blob[1:37].decode()), "rb").read()
        card["tel"] += [n for n, in db.execute("SELECT ZFULLNUMBER FROM ZABCDPHONENUMBER WHERE ZOWNER = ?", (pk,))]
        card["mail"] += [a for a, in db.execute("SELECT ZADDRESS FROM ZABCDEMAILADDRESS WHERE ZOWNER = ?", (pk,))]
    db.close()

safe = lambda s: s.replace("\\", "\\\\").replace(";", "\\;").replace(",", "\\,")
for card in people.values():
    first, last = card["name"]
    lines = ["BEGIN:VCARD", "VERSION:3.0", f"N:{safe(last)};{safe(first)};;;", f"FN:{safe(' '.join(filter(None, card['name'])) or card['org'] or card['nick'] or '')}"]
    lines += [f"NICKNAME:{safe(card['nick'])}"] if card["nick"] else []
    lines += [f"ORG:{safe(card['org'])};"] if card["org"] else []
    lines += ["X-ABShowAs:COMPANY"] if card["company"] else []
    lines += [f"TEL;type=CELL:{safe(n)}" for n in card["tel"]] + [f"EMAIL;type=HOME:{safe(a)}" for a in card["mail"]]
    lines += ["PHOTO;ENCODING=b;TYPE=" + ("PNG" if card["photo"][:4] == b"\x89PNG" else "JPEG") + ":" + base64.b64encode(card["photo"]).decode()] if card["photo"] else []
    sys.stdout.write("\r\n".join(lines + ["END:VCARD", ""]))
