# Part of make_fixture.py (--media): links with titles, documents with text and photos, as people send them. All made up.
HERE = os.path.dirname(os.path.abspath(__file__))
made = os.path.join(args.out, "made"); os.makedirs(made, exist_ok=True)

def ago(month, day, hour=14, back=0):
    """The last time this day of the year came by, so that "in october" always has an answer."""
    now = datetime.datetime.now()
    t = now.replace(month=month, day=day, hour=hour, minute=random.randrange(60), second=random.randrange(60))
    return (t if t < now else t.replace(year=t.year - 1)).replace(year=(t if t < now else t.replace(year=t.year - 1)).year - back).timestamp()

def pdf(name, pages, title=None):
    """A real PDF with text. pages: a list of lists of lines."""
    objs, kids = [None, None, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"], []
    for lines in pages:
        text = "BT /F1 15 Tf 56 730 Td 22 TL " + " ".join("(" + l.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)") + ") Tj T*" for l in lines) + " ET"
        objs.append(f"<< /Length {len(text)} >>\nstream\n{text}\nendstream")
        objs.append(f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents {len(objs)} 0 R /Resources << /Font << /F1 3 0 R >> >> >>")
        kids.append(f"{len(objs)} 0 R")
    objs[0], objs[1] = "<< /Type /Catalog /Pages 2 0 R >>", f"<< /Type /Pages /Kids [{' '.join(kids)}] /Count {len(kids)} >>"
    out, at = b"%PDF-1.4\n", []
    for i, o in enumerate(objs, 1):
        at.append(len(out)); out += f"{i} 0 obj\n{o}\nendobj\n".encode("latin-1")
    start = len(out)
    out += f"xref\n0 {len(objs) + 1}\n0000000000 65535 f \n".encode() + b"".join(f"{a:010d} 00000 n \n".encode() for a in at)
    out += f"trailer << /Size {len(objs) + 1} /Root 1 0 R >>\nstartxref\n{start}\n%%EOF".encode()
    path = os.path.join(made, name); open(path, "wb").write(out); return path

def shot(name, lines):
    """A photo of a paper or a screen: the text drawn into a picture, with no text layer."""
    path = os.path.join(made, name)
    subprocess.run(["sips", "-s", "format", "png", "-Z", "1100", pdf(name + ".pdf", [lines]), "--out", path], stdout=subprocess.DEVNULL, check=True)
    return path

def packed(name, parts):
    path = os.path.join(made, name)
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
        for part, body in parts.items(): z.writestr(part, body)
    return path

def docx(name, lines):
    ns = 'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"'
    return packed(name, {
        "[Content_Types].xml": '<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>',
        "_rels/.rels": '<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="r1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>',
        "word/document.xml": f'<?xml version="1.0"?><w:document {ns}><w:body>' + "".join(f"<w:p><w:r><w:t>{l}</w:t></w:r></w:p>" for l in lines) + "</w:body></w:document>"})

def text_file(name, body):
    path = os.path.join(made, name); open(path, "w").write(body); return path

def heic(name, system, w=640):
    """One of the pictures macOS ships, under the name a phone gives it."""
    path = os.path.join(made, name)
    subprocess.run(["sips", "-s", "format", "jpeg", "-Z", str(w), system, "--out", path], stdout=subprocess.DEVNULL, check=True)
    return path

photo = lambda name: os.path.join(HERE, "photos", name)
USER, DESK = "/Library/User Pictures/", "/System/Library/Desktop Pictures/.thumbnails/"
JPG, PNG, PDF = "image/jpeg", "image/png", "application/pdf"
WORD, XLS, PPT = ("application/vnd.openxmlformats-officedocument." + k for k in ("wordprocessingml.document", "spreadsheetml.sheet", "presentationml.presentation"))
img = lambda path, name="IMG_%04d.jpeg": [(name % random.randrange(1000, 9999) if "%" in name else name, PNG if path.endswith(".png") else JPG, path)]
nothing = "\ufffc"

# What a question can be about: a short name for the message that answers it -> its guid.
answers = {}
def note(name, mid): answers[name] = db.execute("SELECT guid FROM message WHERE ROWID = ?", (mid,)).fetchone()[0]

# Links: the title, the site and what the page says about itself. The address often says nothing.
L = lambda chat, who, url, when, title, site, about="": note(title, msg(chat, who, url, when, link=(title, site, about)))
L("nina", "nina", "https://maps.app.goo.gl/x8Qk2", ago(11, 6, 19), "Kinton Ramen Queen St", "Google Maps", "Japanese restaurant with pork broth noodles, open until 11 PM")
note("we have to go here, the broth is unreal", msg("nina", "nina", "we have to go here, the broth is unreal", ago(11, 6, 19) + 3600))
L("jordan", "jordan", "https://www.youtube.com/watch?v=8pZk1", ago(9, 14), "How to fix a leaking kitchen tap in 5 minutes", "YouTube")
L("theo", "theo", "https://www.nytimes.com/2026/08/02/science/sleep.html", ago(8, 3), "Why Eight Hours of Sleep Is a Myth", "The New York Times", "Researchers say that quality matters more than the number of hours")
L("grace", "grace", "https://docs.google.com/spreadsheets/d/1aB2cD", ago(10, 20), "Launch budget Q4", "Google Docs")
L("work", "grace", "https://www.figma.com/file/9Xy/", ago(12, 3), "Onboarding screens v3", "Figma")
L("work", "jordan", "https://us02web.zoom.us/j/8842217", ago(12, 9), "Join our Cloud HD Video Meeting", "Zoom", "Launch review")
note("zoom for the launch review is this one, 3pm", msg("work", "jordan", "zoom for the launch review is this one, 3pm", ago(12, 9) + 40))
L("trip", "maya", "https://www.booking.com/hotel/jp/gion.html", ago(7, 19), "Gion Garden Ryokan, Kyoto", "Booking.com", "Traditional inn with tatami rooms and an onsen bath")
L("trip", "jordan", "https://www.japan-guide.com/e/e2019.html", ago(7, 22), "Japan Rail Pass: is it worth it?", "japan-guide.com")
L("trip", "nina", "https://www.airbnb.com/rooms/99120", ago(7, 25), "Loft in Shibuya · 2 bedrooms", "Airbnb", "Sleeps four, five minutes from the station")
L("lucas", "lucas", "https://open.spotify.com/playlist/37i9dQ", ago(6, 12), "Summer Drives", "Spotify", "Playlist · 64 songs")
L("lucas", "me", "https://www.ikea.com/ca/en/p/s49", ago(5, 9), "KIVIK Sofa, Tibbleby beige", "IKEA")
L("house", "theo", "https://www.kijiji.ca/v-bikes/7710", ago(4, 21), "Trek road bike, 56 cm, like new", "Kijiji", "$650, pickup in Leslieville")
L("dad", "dad", "https://www.cbc.ca/news/canada/toronto/9.71", ago(11, 28), "Snow storm to hit Toronto this weekend, 25 cm expected", "CBC News")
L("grace", "me", "https://github.com/acme/launchpad/pull/88", ago(12, 11), "Fix crash on first launch by grace-kim · Pull Request #88", "GitHub")
L("coach", "coach", "https://www.strava.com/routes/3310", ago(9, 27), "Don Valley 10K loop", "Strava")
L("maya", "maya", "https://www.allrecipes.com/recipe/23600/", ago(10, 4), "World's Best Lasagna", "Allrecipes", "Layers of beef, sausage and three cheeses")
L("jordan", "me", "https://www.apple.com/ca/shop/refurbished/mac", ago(3, 15), "Refurbished Mac", "Apple")
L("dad", "me", "https://www.aircanada.com/booking/7HQ2", ago(12, 1), "Your booking: Toronto to Vancouver, Dec 27", "Air Canada")

# Documents: often the name says nothing, and what one remembers is inside.
F = lambda chat, who, text, when, path, mime, name=None: note(os.path.basename(path), msg(chat, who, text or nothing, when, attach=[(name or os.path.basename(path), mime, path)]))
F("maya", "maya", None, ago(8, 27), pdf("scan_0827.pdf", [["RESIDENTIAL TENANCY AGREEMENT", "Lease between the landlord R. Wolfe and the tenants", "Unit 4, 1180 Quince Street West, Toronto", "Rent: $2,450 per month, due on the first day", "Term: September 1 to August 31"], ["Pets are allowed with written consent.", "The deposit equals one month of rent."]]), PDF)
note("can you sign page 2 and send it back", msg("maya", "maya", "can you sign page 2 and send it back", ago(8, 27) + 300))
F("landlord", "landlord", "please keep this for your records", ago(11, 2), pdf("notice.pdf", [["NOTICE OF RENT INCREASE", "From February 1 the rent of unit 4 is $2,511", "The guideline for this year is 2.5 percent"]]), PDF)
F("grace", "grace", "final one, promise", ago(12, 4), packed("deck_final_v7.pptx", {"[Content_Types].xml": "<Types/>", "ppt/slides/slide1.xml": "<a:t>Launch plan</a:t><a:t>Go to market in January</a:t>", "ppt/slides/slide2.xml": "<a:t>Pricing: 12 dollars per seat</a:t><a:t>First customers: bakeries and flower shops</a:t>"}), PPT)
F("grace", "grace", None, ago(11, 18), packed("Book3.xlsx", {"[Content_Types].xml": "<Types/>", "xl/sharedStrings.xml": "<si><t>Marketing spend</t></si><si><t>Billboard on King Street</t></si><si><t>Influencers</t></si><si><t>Total</t></si>"}), XLS)
F("dev", "dev", "draft, tell me what you think", ago(10, 8), docx("Untitled 2.docx", ["Employment offer", "We are happy to offer you the position of senior backend engineer.", "Salary: 145,000 per year, start on November 3", "Four weeks of vacation"]), WORD)
F("dad", "dad", None, ago(4, 12), pdf("T4_2025.pdf", [["Statement of Remuneration Paid", "Employer: Northern Rail", "Income tax deducted 11,204.18"]]), PDF)
F("nina", "nina", "for the visa", ago(6, 30), pdf("form-7b.pdf", [["Travel insurance certificate", "Insured: Nina Rossi", "Covers medical costs in Japan up to 100,000", "Policy number TR-55821"]]), PDF)
F("coach", "coach", "stick to it!!", ago(9, 2), pdf("plan.pdf", [["Half marathon training plan", "Week 1: easy run 5 km, rest, intervals 6 x 400 m", "Week 2: long run 12 km"]]), PDF)
F("trip", "nina", None, ago(10, 30), pdf("e-ticket.pdf", [["Electronic ticket receipt", "Toronto YYZ to Tokyo HND, flight AC1", "Departure April 4, seat 31K", "Booking reference QX7PLM"]]), PDF)
F("house", "lucas", "wifi and all the codes", ago(3, 3), text_file("house.txt", "Router: BeanBag5G\nPassword: velvet-otter-19\nGarage code 5521\nAlarm code 8840\n"), "text/plain")
F("mom", "mom", None, ago(11, 21), pdf("Dumplings.pdf", [["Grandma's pork dumplings", "500 g ground pork, napa cabbage, ginger, chives", "Fold, then steam for eight minutes"]]), PDF, "Scan 3.pdf")
F("jordan", "me", "my cv", ago(2, 11), pdf("resume.pdf", [["Curriculum vitae", "Product designer, five years at small studios", "Skills: prototyping, type, motion"]]), PDF)
F("theo", "theo", None, ago(5, 28), text_file("card.vcf", "BEGIN:VCARD\nFN:Marta Plumbing\nTEL:+1 416 555 0177\nEND:VCARD\n"), "text/vcard", "Marta Plumbing.vcf")
F("lucas", "lucas", "here is the manual", ago(1, 17), pdf("GX-200.pdf", [["Espresso machine GX-200", "Descale every two months", "Error E4: the water tank is empty"]]), PDF)

# Photos: a phone names them IMG_1234, so only what is in them helps.
P = lambda chat, who, when, path, text=None, name="IMG_%04d.jpeg", what=None: note(what or os.path.basename(path), msg(chat, who, text or nothing, when, attach=img(path, name)))
P("jordan", "jordan", ago(10, 17, 20), shot("receipt.png", ["TRATTORIA NERO", "Table 12     Oct 17", "2 x Tagliatelle       46.00", "1 x Tiramisu           9.50", "Tax                    7.22", "TOTAL                 62.72", "Thank you, see you soon"]), name="IMG_%04d.png")
P("theo", "theo", ago(5, 14), shot("receipt2.png", ["HOME HARDWARE", "Paint roller       12.99", "White paint 4 L    58.00", "TOTAL              80.22", "VISA **** 4410"]), name="IMG_%04d.png")
P("grace", "grace", ago(12, 8), shot("board.png", ["Sprint goals", "1. login with Apple", "2. dark mode", "3. fewer crashes", "Owner: Grace"]), "from the whiteboard", name="IMG_%04d.png")
P("maya", "maya", ago(9, 9), shot("parking.png", ["PARKING PERMIT", "Zone 7C", "Plate ABCD 123", "Valid until June 30"]), name="Screenshot %d.png")
P("nina", "nina", ago(11, 30), shot("wifi.png", ["Welcome to Cafe Lune", "WiFi: lune-guest", "Password: croissant88"]), name="IMG_%04d.png")
P("trip", "maya", ago(8, 15), shot("board2.png", ["Boarding pass", "CHEN / MAYA", "Gate B14   Seat 22A", "Boarding 17:45"]), name="Screenshot %d.png")
P("mom", "mom", ago(7, 8), photo("dog.jpg"))
P("lucas", "lucas", ago(6, 20), photo("pizza.jpg"))
P("nina", "me", ago(7, 11), photo("concert.jpg"), "wow")
P("jordan", "jordan", ago(2, 22), photo("cake.jpg"))
P("theo", "theo", ago(10, 25), photo("car.jpg"))
if os.path.exists(photo("beach.jpg")): P("lucas", "lucas", ago(8, 9), photo("beach.jpg"))
if os.path.exists(photo("cat.jpg")): P("grace", "grace", ago(9, 19), photo("cat.jpg"))
for chat, who, when, system in [("dad", "dad", ago(8, 2), USER + "Animals/Owl.heic"), ("lucas", "lucas", ago(7, 29), USER + "Animals/Zebra.heic"), ("mom", "mom", ago(6, 3), USER + "Flowers/Sunflower.heic"),
                                ("theo", "theo", ago(12, 12), USER + "Instruments/Guitar.heic"), ("coach", "coach", ago(11, 11), USER + "Sports/Basketball.heic"), ("nina", "nina", ago(5, 20), USER + "Nature/Cactus.heic"),
                                ("jordan", "jordan", ago(8, 21), DESK + "Big Sur Mountains.heic"), ("maya", "maya", ago(8, 22), DESK + "Catalina Sunset.heic")]:
    if os.path.exists(system): P(chat, who, when, heic(f"{seq[0]}.jpg", system), what=os.path.basename(system))

# Texts that need more than their words.
M = lambda chat, who, text, when: note(text, msg(chat, who, text, when))
M("jordan", "jordan", "the plumber wants 180 for the bathroom", ago(9, 16))
M("theo", "me", "my flight gets in at 9:40 on thursday", ago(11, 12))
M("lucas", "lucas", "i am moving out at the end of april, sorry guys", ago(2, 27))
M("house", "lucas", "the landlord comes by on monday to look at the heater", ago(11, 16))
M("coach", "coach", "practice is cancelled tonight, the gym is flooded", ago(10, 6))
M("dad", "dad", "mom's surgery is on the 14th at Mount Sinai", ago(6, 9))
M("nina", "nina", "my new number from january is 416 555 0190", ago(12, 14))
M("maya", "maya", "table for six at Bar Volta, friday 7:30, under my name", ago(12, 8))
M("grace", "grace", "the client said yes!!! contract comes monday", ago(12, 10))
M("jordan", "me", "sorry i missed your birthday, drinks on me", ago(8, 18))
M("theo", "theo", "locker combo is 14 32 8", ago(9, 5))
M("lucas", "me", "i left the spare keys with the neighbour in 3B", ago(7, 3))
M("nina", "nina", "allergic to cashews btw, tell the chef", ago(12, 7))
M("dad", "dad", "grandpa's old cottage sold for 410", ago(5, 2))
M("mom", "mom", "dentist for you on january 9 at 10, dont forget", ago(12, 15))
M("grace", "me", "standup moves to 9:15 from now on", ago(10, 1))

# And the noise around it: everyday texts that share words with the questions.
NOISE = ("did you see the link i sent|send me the pdf again|nice photo|that receipt was crazy|the lease is up soon|ramen tonight?|i want ramen|the dog is asleep|my dog ate it|"
         "what a sunset|the budget is tight|that ticket was expensive|i lost the file|cannot open the file|check the document|the deck looks good|nice slides|love that playlist|"
         "wifi is slow today|what's the password again|insurance is a scam|training was hard|my flight is late|recipe please|the plan changed|pizza again?|that concert was loud|"
         "the car needs gas|is the sofa comfy|new keys work|the contract is boring|that video is funny|the article was long|rent went out today|parking was full|happy birthday!").split("|")
for i in range(900):
    chat = random.choice(["jordan", "nina", "theo", "lucas", "dad", "grace", "maya", "mom", "dev", "house", "work", "trip"])
    msg(chat, "me" if random.random() < 0.45 else random.choice(chats[chat][1]), random.choice(NOISE), NOW - random.random() * 800 * DAY)

import json
json.dump(answers, open(os.path.join(args.out, "answers.json"), "w"), indent=1, ensure_ascii=False)
