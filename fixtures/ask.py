"""Run by make_fixture.py --ask FILE: the talks of these files, and ask-keys.json beside chat.db with the text (guid) that each key names. ask.json is for trying Ask by hand: each of its questions names the texts
that answer it."""
keys = {}
midnight = datetime.datetime.now().replace(hour=0, minute=0, second=0, microsecond=0)
sunday = midnight - datetime.timedelta(days=(midnight.weekday() + 1) % 7) # a week starts on Sunday, as in the search
for talk in ASK["talks"]:
    day = midnight - datetime.timedelta(days=talk["d"]) if "d" in talk else sunday + datetime.timedelta(weeks=talk["week"], days=["sun", "mon", "tue", "wed", "thu", "fri", "sat"].index(talk["day"]))
    h, m = map(int, talk["at"].split(":"))
    t = day.replace(hour=h, minute=m).timestamp()
    for i, (who, text, key, minutes) in enumerate([*line, None, 1][:4] if len(line) < 4 else line for line in talk["lines"]):
        t += 0 if not i else (minutes or 1) * 60
        msg(talk["chat"], who, text, t)
        if key:
            assert key not in keys, key
            keys[key] = f"FAKE-{seq[0]:07d}"
json.dump(keys, open(os.path.join(args.out, "ask-keys.json"), "w"))
