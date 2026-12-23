# Part of make_fixture.py (--shapes): photos, films, links and files that are hard to show. All made up; the pictures and films are those of macOS.
def pixels(name, w, h, at):
    """A PNG of w x h points. at(x, y) gives the four numbers of a point, both from 0 to 1."""
    path = os.path.join(args.out, name)
    raw = b"".join(b"\0" + b"".join(bytes(at(x / w, y / h)) for x in range(w)) for y in range(h))
    part = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    open(path, "wb").write(b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)) + part(b"IDAT", zlib.compress(raw, 1)) + part(b"IEND", b""))
    return path
def sized(name, source, *how):
    path = os.path.join(args.out, name)
    subprocess.run(["sips", *how, source, "--out", path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
    return path
fade = lambda x, y: (int(40 + 200 * x), int(90 + 100 * y), int(220 - 150 * x), 255)
round_one = lambda x, y: (255, 159, 10, 255) if (x - .5) ** 2 + (y - .5) ** 2 < .1 else (0, 0, 0, 0)
FILMS = [p for p in (f"/System/Library/PrivateFrameworks/{n}" for n in (
    "SiriUI.framework/Versions/A/Resources/Siri - 480 x 250 (Dark).mp4", "SiriUI.framework/Versions/A/Resources/Siri Blob.mov",
    "Slideshows.framework/Versions/A/Resources/Content/Styles/Classic.mrbStyle/Contents/Resources/Preview.mov")) if os.path.exists(p)]
s = lambda hours: NOW - hours * 3600
shape = lambda who, name, mime, path, hours: msg(who, who, "\ufffc", s(hours), attach=[(name, mime, path)])
phone = os.path.join(HERE, "photos", "beach.jpg")
shape("maya", "IMG_4001.HEIC", "image/heic", sized("phone.heic", phone, "-s", "format", "heic", "-z", "3024", "4032"), 1)
for i, film in enumerate(FILMS): shape("alex", f"IMG_{4010 + i}.MOV", "video/quicktime", film, 2 + i)
shape("sam", "Screenshot 2026-12-20 at 9.41.12 AM.png", "image/png", pixels("screen.png", 390, 844, lambda x, y: (255, 255, 255, 255) if y > .12 else (0, 122, 255, 255)), 5)
shape("priya", "panorama.png", "image/png", pixels("wide.png", 1800, 200, fade), 6)
shape("priya", "whole chat.png", "image/png", pixels("tall.png", 200, 2400, fade), 7)
shape("mom", "clear.png", "image/png", pixels("clear.png", 300, 300, round_one), 8)
shape("mom", "tiny.png", "image/png", pixels("tiny.png", 24, 24, lambda x, y: (255, 59, 48, 255)), 9)
shape("dev", "white.png", "image/png", pixels("white.png", 300, 300, lambda x, y: (255, 255, 255, 255)), 10)
shape("dev", "black.png", "image/png", pixels("black.png", 300, 300, lambda x, y: (18, 18, 18, 255)), 11)
shape("sam", "party.gif", "image/gif", sized("party.gif", os.path.join(HERE, "photos", "concert.jpg"), "-s", "format", "gif", "-Z", "320"), 12)
for i in range(30): shape(["maya", "alex", "sam", "mom", "priya", "dev"][i % 6], f"IMG_{4100 + i}.jpg", "image/jpeg", wall(i), 24 * 9 * (i + 1)) # some months of them
db.execute("UPDATE attachment SET is_sticker = 1 WHERE transfer_name = 'clear.png'") if args.search else None
# A link with a title that never ends, one with a picture that stands, one that is only an address, and a page that says nothing but its site.
msg("alex", "alex", "https://www.longnames.example/2026/12/the-title", s(13), link="Everything we know so far about the new line, the stations it will have, and why nobody can say when the first train will leave", attach=card(9))
msg("sam", "sam", "https://www.tallpicture.example/p/9", s(14), link="A picture that stands", attach=[("77.pluginPayloadAttachment", "", pixels("standing.png", 200, 360, fade))])
msg("maya", "maya", "https://www.averyveryverylongnameofasitethatneverends.example/a", s(15))
msg("dev", "dev", "https://www.nothing.example", s(16), link="nothing.example")
for i, (name, mime, body) in enumerate([("Budget 2027.xlsx", XLS, b"PK"), ("song.mp3", "audio/mpeg", b"ID3"), ("holiday photos.zip", "application/zip", b"PK\5\6" + b"\0" * 18), ("invite.ics", "text/calendar", b"BEGIN:VCALENDAR\r\nEND:VCALENDAR\r\n"),
                                        ("notes.txt", "text/plain", b"milk\neggs\nbread\n"), ("no ending", "application/octet-stream", b"?")]):
    path = os.path.join(args.out, f"file{i}"); open(path, "wb").write(body)
    shape("sam", name, mime, path, 17 + i)
