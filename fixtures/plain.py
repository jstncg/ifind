# Part of make_fixture.py (--plain): 428 made-up texts of everyday life, which the questions ask about, among 4,500 real ones by strangers.
# The real ones are the SMS Spam Collection of Almeida and Hidalgo (UCI Machine Learning Repository, 228), names removed by them. Downloaded once, not kept in this repo.
import io, json, urllib.request
HERE = os.path.dirname(os.path.abspath(__file__))
kept = os.path.join(HERE, "out", "sms.txt")
if not os.path.exists(kept):
    data = urllib.request.urlopen("https://archive.ics.uci.edu/static/public/228/sms+spam+collection.zip", timeout=60).read()
    lines = zipfile.ZipFile(io.BytesIO(data)).read("SMSSpamCollection").decode().splitlines()
    os.makedirs(os.path.dirname(kept), exist_ok=True)
    open(kept, "w").write("\n".join(sorted({l.split("\t", 1)[1].strip() for l in lines if l.startswith("ham\t")})))
people = [k for k in chats if k != "maya_sms"]
for text in open(kept).read().splitlines():
    chat = random.choice(people)
    msg(chat, "me" if random.random() < 0.45 else random.choice(chats[chat][1]), text, NOW - random.random() * 900 * DAY)
answers = json.load(open(os.path.join(args.out, "answers.json")))
for chat, sender, text, when in json.load(open(os.path.join(HERE, "plain.json"))):
    mid = msg(chat, sender, text, datetime.datetime.strptime(when, "%Y-%m-%d %H:%M").timestamp())
    answers[text] = db.execute("SELECT guid FROM message WHERE ROWID = ?", (mid,)).fetchone()[0]
json.dump(answers, open(os.path.join(args.out, "answers.json"), "w"), indent=1, ensure_ascii=False)
