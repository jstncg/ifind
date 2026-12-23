# Part of make_fixture.py (--bubbles): texts that say "address", and texts that say "emily" next to four people called Emily (mac/e2e/bubbles.json and the stills). All made up.
MONTH = int(35 * DAY * 1e9) # everything else is older than these
db.execute("UPDATE message SET date = date - ?", (MONTH,)); db.execute("UPDATE chat_message_join SET message_date = message_date - ?", (MONTH,))
TODAY = NOW - datetime.datetime.now().replace(hour=0, minute=0, second=0, microsecond=0).timestamp()
h = lambda hours: NOW - hours * min(3600, TODAY / 10) # always today: right after midnight an hour is a few seconds, or "today" finds nothing and the order is another one
def at(days, clock):
    """Some days ago at this time of the day."""
    hour, minute = map(int, clock.split(":"))
    return (datetime.datetime.now().replace(hour=hour, minute=minute, second=0) - datetime.timedelta(days=days)).timestamp()

for chat, who, text, when in [
    ("maya", "me", "sent you the address, its the red door next to the bakery", h(1.3)),
    ("priya", "me", "my new address is 215 juniper st", h(3.7)),
    ("ski", "alex", "address for saturday is 48 Thistledew Lane, gate code is on the fridge", h(9.1)),
    ("marcus", "marcus", "whats the address again", at(1, "18:30")),
    ("dana", "dana", "Hi, a quick reminder for the move on Thursday. The elevator is booked from 9 to 11, so please send the movers the new address tonight, 215 Juniper St, side entrance next to the flower shop. "
     "They call ten minutes before they arrive, and someone has to be there to sign for the key.", at(2, "10:05")),
    ("mom", "mom", "What is your new address? Aunt Rosa wants to send you a card", at(4, "19:41")),
    ("emily1", "emily1", "is 77 juniper still your address", at(8, "17:52")),
    ("dev", "me", "the address on the invite is wrong, its 215 not 251", at(11, "20:26")),
    ("sam", "sam", "my email address changed btw", at(14, "15:30")),
    ("priya", "me", "can you text me your address, want to drop something off", at(20, "12:16")),
    ("dev", "dev", "https://www.longlink.example/" + "/".join(f"part{i}of9andmore" for i in range(1, 26)), at(17, "10:10")),
    ("dev", "dev", "longlink two: https://www.longlink.example/" + "-".join(f"word{i}" for i in range(1, 60)), at(18, "10:10")),
    # who says "emily"
    ("marcus", "marcus", "emily just landed", h(0.3)),
    ("maya", "me", "did emily text you back yet", h(1.6)),
    ("ski", "sam", "emily has the spare key", h(4.4)),
    ("mom", "mom", "Is Emily coming on Sunday?", at(2, "11:38")),
    ("priya", "me", "tell emily happy birthday!!", at(1, "20:12")),
    ("alex", "alex", "wait is emily's party this friday or next", at(4, "22:19")),
    ("dana", "dana", "Emily at the front desk has your package", at(6, "13:03")),
    ("dana", "dana", "ask for emily if i am not there", at(6, "12:58")),
    ("dev", "me", "emily is driving so we have two extra seats", at(10, "16:45")),
    ("ski", "alex", "emily and i can bring the tent", at(19, "08:57")),
    # what the four write themselves
    ("emily1", "emily1", "ok leaving now, there in 20", h(0.2)),
    ("emily1", "me", "perfect, doors open at 8", h(0.25)),
    ("emily2", "emily2", "haha no way", h(2.1)),
    ("emily2", "me", "what time do we start tomorrow", h(2.2)),
    ("emily1_mail", "emily1_mail", "sent the photos from my laptop", h(5)),
    ("emily3", "emily3", "Thanks again for the lift!", h(9.4)),
    ("emily1", "me", "table is booked for four", at(1, "17:02")),
    ("emily4", "emily4", "see you at the gym at 7", at(3, "15:44")),
    # six people called Noah, three groups with one of them in it, and one with the name in its title
    ("football", "noah6", "i can bring the ball", h(2.8)),
    ("noahdana", "dana", "keys are with the front desk", at(1, "14:20")),
    ("cottage", "marcus", "who has the big cooler", at(3, "12:05")),
    ("party", "priya", "balloons are done", at(8, "18:20")),
    ("robin1", "robin1", "my umbrella is broken", at(7, "09:20")),
    ("garden", "robin2", "the umbrella is in the shed", at(6, "09:20")),
    ("noah1", "me", "running late, start without me", h(0.9)),
    ("noah2", "noah2", "that worked, thank you", at(1, "10:31")),
    ("noah3", "noah3", "see you on sunday", at(2, "19:18")),
    ("noah4", "noah4", "cake was amazing", at(5, "21:40")),
    ("noah5", "me", "sent you the invoice", at(12, "09:15")),
    ("maya", "maya", "noah is picking us up at 9", h(1.9)),
    ("marcus", "me", "ask noah about the tickets", at(1, "16:44")),
]: msg(chat, who, text, when)
# a long list: 900 texts with one word, many of them long, the word at the beginning, in the middle or at the end
for i in range(900):
    rest = " ".join(random.choice("we could bring the big blue tent and some food for all of them before it gets dark near the old lake house again".split()) for _ in range(random.choice([3, 8, 60])))
    msg("dev", "me" if i % 3 else "dev", [f"kettle number {i} {rest}", f"{rest} kettle {i} {rest}", f"{rest} the kettle {i}"][i % 3 if i % 2 else 2], at(40 + i // 10, "12:00") - i)
