# Part of make_fixture.py (--kinds): what the filters list. All made up; the pictures are the desktop pictures of macOS.
walls = sorted(os.path.join(r, f) for r, _, fs in os.walk("/System/Library/Desktop Pictures") for f in fs if f.endswith((".heic", ".jpg", ".png")) and "Solid" not in r)
def wall(i):
    out = os.path.join(args.out, f"wall{i % len(walls)}.jpg")
    if not os.path.exists(out): subprocess.run(["sips", "-s", "format", "jpeg", "-Z", "900", walls[i % len(walls)], "--out", out], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
    return out
def card(i): return [(f"{i}.pluginPayloadAttachment", "", wall(i))]
def place(name):
    path = os.path.join(args.out, "place.vcf")
    open(path, "w").write(f"BEGIN:VCARD\nVERSION:3.0\nFN:{name}\nitem1.URL;type=pref:http://maps.apple.com/?ll=43.64,-79.38&q={name}\nEND:VCARD\n")
    return [(f"{name}.loc.vcf", "text/x-vlocation", path)]

k = lambda i: d(0.02 + i / 50)
msg("maya", "maya", "https://www.icloud.com/sharedalbum/#B0kFakeAlbum1", k(1), link="lake weekend", attach=card(1))
msg("maya", "maya", "https://www.icloud.com/notes/0fakeNote1#Manifesto", k(2), link="Manifesto")
msg("alex", "alex", "https://www.icloud.com/notes/0fakeNote2#Korea_Trip_Stuff", k(3), link="Korea Trip Stuff")
msg("ski", "sam", "https://www.icloud.com/reminders/0fakeList#Packing_List", k(4), link="Packing List")
msg("dev", "dev", "https://docs.google.com/document/d/1FakeDoc/edit", k(5), link="Offsite plan")
msg("dev", "dev", "https://www.icloud.com/notes/0fakeNote3#%3Cimg%20src%3Dx%20onerror%3D%22window.__hacked%3D1%22%3E", d(9))
for i, (who, url, title) in enumerate([("maya", "https://www.stargazers.example/night-sky", "The best places to see the night sky"), ("alex", "https://www.example.com/no-picture", "A page with no picture"),
        ("sam", "https://www.trails.example/bruce", "Bruce Trail: 9 day hikes near the city"), ("mom", "https://www.kitchen.example/lemon-pasta", "One-pan lemon pasta"), ("priya", "https://www.example.org/ceramics", "Weekend ceramics class")]):
    msg(who, who, url, k(6 + i), link=title, attach=None if i == 1 else card(4 + i * 3))
msg("maya", "maya", "\ufffc", k(12), attach=place("Union Station"))
# What a card has to show well: a place whose page has the same name, a link with no title, a white page with a very long name.
msg("sam", "sam", "https://maps.apple.com/?q=Riverdale%20Farm&ll=43.667,-79.361", d(6), link="Riverdale Farm")
msg("alex", "alex", "https://www.untitled.example/a/42", d(6.5))
LONG = "Harbourfront_community_centre-minutes of the annual general meeting with all of the appendices and the corrections-version_7_signed"
msg("dev", "dev", "\ufffc", d(7), attach=[(f"{LONG}.pdf", "application/pdf", pdf("long.pdf", [["Minutes of the annual general meeting", "Everybody was there."]]))])
msg("alex", "alex", "https://maps.apple.com/?address=10%20Quince%20St%20E,%20Toronto&q=Movie%20Night", k(13), link="Movie Night", attach=card(7))
msg("mom", "mom", "\ufffc", k(14), attach=place("CL"))
for i in range(14):
    who = ["maya", "alex", "sam", "mom", "priya", "dev"][i % 6]
    msg(who, who if i % 4 else "me", "\ufffc", k(16 + i), attach=[(f"IMG_{2100 + i}.jpg", "image/jpeg", wall(i * 2 + 1))])
