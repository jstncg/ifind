// What iFind knows about words. How a text is cut into them (tokens), which ones are the same word written in another way (SAME, GROUPS), another form of it (stem, FORMS) or close to it (CLOSE), which ones say little (STOP),
// and which kinds of things a text has in it: an address, a link, a price, a time (detectKinds).
/** One bit for each kind. */
export const KIND = {
  address: 1, link: 2, phone: 4, email: 8, money: 16, time: 32, code: 64, attachment: 128, flight: 256, date: 512, photo: 1024, file: 2048,
};

const STREET = "st|street|ave|avenue|rd|road|blvd|boulevard|dr|drive|ln|lane|way|cres|crescent|ct|court|pl|place|pkwy|parkway|hwy|highway|terrace|ter|circle|cir|sq|square";
const RX = {
  address: new RegExp(`\\b\\d{1,6}[a-z]?\\s+(?:[a-z0-9'.-]+\\s+){0,4}(?:${STREET})\\b|\\b(?:apt|unit|suite)\\s*#?\\s*\\d+|\\b(?:${STREET})\\s+\\d{1,3}\\b`),
  postal: /\b[A-Za-z]\d[A-Za-z][ -]?\d[A-Za-z]\d\b|\b[A-Z]{2}\s+\d{5}(?:-\d{4})?\b/,
  link: /https?:\/\/\S+|\bwww\.\S+|\b[a-z0-9-]+\.(?:com|ca|org|net|io|co|app|ly|gg|tv|me|dev)(?:\/\S*)?\b/,
  phone: /(?:\+?1[ .-]?)?\(?\b\d{3}\)?[ .-]?\d{3}[ .-]?\d{4}\b/,
  email: /\b[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}\b/,
  money: /\$\s?\d|\b\d+(?:\.\d+)?\s?(?:dollars|bucks|usd|cad|k)\b|\b(?:venmo|etransfer|e-transfer|interac|zelle|paypal)\b|\b\d+(?:\.\d+)?\s*(?:\/|per\s)(?:day|hr|hour|night|month|mo|week|person|each)\b|\b\d[\d,.]*\s+(?:each|total|base)\b|\b\d[\d,.]*\s+w\/?\s?tip\b|\bfor the \d+\b|\bthe \d{2,} for\b|\b(?:wants|paid|pay|owe|costs?|was|is) \d[\d,.]*\b/,
  time: /\b\d{1,2}(?::\d{2})?\s?(?:am|pm)\b|\b\d{1,2}:\d{2}\b|\b(?:noon|midnight)\b/,
  date: /\b(?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\.?\s+\d{1,2}(?:st|nd|rd|th)?\b|\b\d{1,2}\/\d{1,2}(?:\/\d{2,4})?\b|\bthe \d{1,2}(?:st|nd|rd|th)\b|\b(?:mon|tues?|wed|thu|thurs|fri|sat|sun)[a-z]*day\b/,
  codeWord: /\b(?:password|passcode|pw|pwd|pin|code|combo|combination|buzzer|login|wifi|wi-fi)\b[^\n]{0,30}?\b[\w!@#$%^&*.-]*\d[\w!@#$%^&*.-]*\b/,
  flight: /\b(?:AC|WS|UA|AA|DL|B6|AS|WN|F8|PD|BA|AF|LH|KL)\s?\d{2,4}\b/,
  flies: /\b(?:lands?|landing|landed) (?:at |in |around |by |@ ?)?\d|\bboarding (?:at|in|pass|starts|\d)|\bterminal \d/, // "ac 871 lands 640pm terminal 1": nobody types the letters of a flight in capitals
};
// Looks like a password: only for the order of the results, when you search for one. Nothing is stored or sent because of it.
const SECRETISH = /^(?=.*[a-z])(?=.*\d)[\w!@#$%^&*.-]{6,}$/i;
// But "2pm-4pm", "63miles", "2morrow" and "every1" are no secret.
const UNIT = "(?:[ap]m?|th|st|nd|rd|ish|x|k|kms?|kgs?|g|[gmt]b|m|[cm]m|mi|miles?|mph|kmh|h|hrs?|hours?|mins?|minutes?|s|secs?|days?|nights?|weeks?|months?|yrs?|years?|lbs?|ft|in|oz|ml|l|ppl|people|pax|beds?|bedrooms?|bedrms?|bdrms?|br|pcs|pts|usd|cad|bucks|px|hz|w|v)?";
const PLAIN = new RegExp(`^\\d[\\d.,]*${UNIT}(?:-\\d[\\d.,]*${UNIT})?[.!]*$|^(?:2(?:day|mor?row|moro|marrow|mrw|nite|night|nights|gether|getha)|4(?:got|get|gotten|give|ever|eva)|(?:gr|l|h|w|m|str|st|cre|ear)8\\w*|(?:any|some|every|no)1s?)[.!]*$`, "i");
const secret = (w) => SECRETISH.test(w) && !PLAIN.test(w);

/** Most texts have no digit, and then only these words, a link or an address for mail can say a kind. Every text is read at each start, so the long patterns see only those that they can fit. */
const SAYS_KIND = /\b(?:venmo|e-?transfer|interac|zelle|paypal|noon|midnight|(?:mon|tue|wed|thu|fri|sat|sun)[a-z]*day)\b/;

export function detectKinds(text, attachments = 0) {
  let k = attachments > 0 ? KIND.attachment : 0;
  const lower = text.toLowerCase(), digit = /\d/.test(text);
  if (/[.:]/.test(text) && RX.link.test(lower)) k |= KIND.link;
  if (text.includes("@") && RX.email.test(lower)) k |= KIND.email;
  if (digit || SAYS_KIND.test(lower)) {
    if (RX.money.test(lower)) k |= KIND.money;
    if (RX.time.test(lower)) k |= KIND.time;
    if (RX.date.test(lower)) k |= KIND.date;
  }
  if (!digit) return k;
  if (RX.address.test(lower) || RX.postal.test(text) || addressIn(text)) k |= KIND.address;
  if (RX.phone.test(lower)) k |= KIND.phone;
  if (RX.flight.test(text) || RX.flies.test(lower)) k |= KIND.flight;
  if (RX.codeWord.test(lower) || (!(k & (KIND.link | KIND.email)) && text.split(/\s+/).some((w) => secret(w.replace(/[,]$/, ""))))) k |= KIND.code;
  return k;
}

const GROUPS = [
  ["password", "passcode", "pw", "pwd", "pass", "login"],
  ["wifi", "network", "internet"],
  ["address", "addy", "addr"],
  ["thanks", "ty", "thank"],
  ["because", "cause"],
  ["recommend", "rec", "recs", "recommendation", "recommended", "suggestion", "suggest"],
  ["apartment", "apt", "condo", "unit"],
  ["picture", "pic", "pics", "photo", "photos", "pictures", "image", "images", "snap", "snapshot"],
  ["document", "documents", "docs"],
  ["spreadsheet", "excel", "xls", "xlsx"],
  ["slides", "deck", "presentation", "powerpoint", "ppt", "pptx", "keynote"],
  ["screenshot", "screenshots", "screengrab"],
  ["resume", "cv", "curriculum"],
  ["snowstorm", "blizzard"],
  ["bike", "bicycle", "bikes"],
  ["car", "auto", "automobile"],
  ["faucet", "tap"],
  ["tv", "television"],
  ["fridge", "refrigerator"],
  ["vacation", "holiday", "vacay"],
  ["1", "one"], ["10", "ten"], ["1st", "first"], ["2nd", "second"],
  ["january", "jan"], ["february", "feb"], ["august", "aug"], ["september", "sept"], ["october", "oct"], ["november", "nov"], ["december", "dec"],
  ["monday", "mon"], ["tuesday", "tues", "tue"], ["wednesday", "weds"], ["thursday", "thurs", "thu"], ["friday", "fri"], ["saturday", "sat"],
  ["number", "num", "#", "digits"],
  ["phone", "cell", "mobile"],
  ["restaurant", "resto", "restaurants"],
  ["money", "cash", "dollars"],
  ["etransfer", "interac", "venmo", "zelle", "paypal"],
  ["dinner", "supper"],
  ["groceries", "grocery"],
  ["gift", "present", "gifts"],
  ["movie", "film", "movies"],
  ["doctor", "doc", "dr"],
  ["minutes", "mins", "min"],
  ["favorite", "fav", "fave"],
  ["video", "vid", "clip"],
  ["airport", "terminal"],
  ["flight", "plane"],
  ["ticket", "tickets"],
  ["code", "combo", "combination", "pin", "passcode"],
  ["graduation", "grad"],
  ["discount", "promo", "coupon"],
  ["prescription", "rx"],
  ["sofa", "couch"],
  ["babysit", "babysitting", "babysitter", "watch the kids"],
];

/** Words that mean nearly the same: whoever remembers one may have read the other. They count less than the word itself. */
const CLOSE = `
contract lease agreement tenancy rental
rent rental lease
offer position job employment role hired
job work career
salary pay wage compensation income
noodle noodles ramen pho udon soba broth
restaurant diner bistro cafe trattoria menu table eat food
italian pasta spaghetti lasagna tagliatelle trattoria pizza
japanese ramen sushi izakaya
coffee espresso latte cappuccino cafe
faucet tap sink plumber plumbing
plumber plumbing
drip dripping leak leaking leaky
fix repair fixing mend
puppy dog dogs pup doggo canine
kitty cat cats kitten feline
bird owl parrot
horse pony zebra
car vehicle truck
bike cycling cycle
used secondhand refurbished preowned
snowstorm snow storm snowfall
storm rain thunderstorm hurricane
concert gig show crowd stage performance band
crowd audience people
party celebration bash
wedding marriage engagement
hotel airbnb stay ryokan inn hostel motel loft lodging accommodation booking
trip travel journey vacation tour itinerary
flight airline airport boarding plane fly ticket
ticket boarding pass
train rail railway
insurance coverage policy
manual instructions guide handbook
machine maker appliance
increase raise hike rising going
letter notice
sick ill flu fever cold
doctor physician clinic hospital
surgery operation hospital
hospital er emergency ambulance
dentist dental teeth tooth
medicine medication pills prescription
allergy allergic allergies intolerant
nut nuts peanut peanuts cashew cashews almond almonds walnut
kid kids child children baby son daughter
beach sea ocean shore coast sand
mountain mountains hill peak hike
hike hiking trail walk
sunset sunrise dusk evening sky
flower flowers sunflower rose bouquet
cake dessert pastry birthday
drink drinks beer wine cocktail
budget spending spend expenses costs
marketing advertising ads campaign
invoice bill receipt
tax taxes
sofa couch
heater heating heat furnace radiator
broken broke cracked damaged
cancel cancelled canceled postponed called
move moving moved relocate
agree agreed yes approved accepted
sold sell sale selling
buy bought purchase purchased order ordered
key keys
lock locker padlock
garage parking
password passcode login
exercise workout gym training run running
training workout plan
marathon race run running 10k
route loop map path
lesson class course
exam test quiz
school university college
meeting call standup sync zoom
zoom meeting call video
design mockup screens figma prototype
bug crash error issue
whiteboard board notes
article news story
song music playlist album track
movie film trailer
cooking cook recipe
apartment flat condo unit suite
house home place cottage cabin
mom mother
dad father
grandpa grandfather
grandma grandmother
boyfriend girlfriend partner
funny hilarious lol
angry mad upset
sorry apologize apology
forget forgot forgotten miss missed
remind reminder remember
lend lent borrow borrowed owe
leave left leaving
pick pickup collect
start starts begin begins
end ends finish over
reschedule rescheduled moved postponed
sleep nap asleep bed
arrive arrives land lands landing
eat allergic vegan vegetarian gluten dairy halal kosher diet
soup broth stew ramen chowder
breakfast brunch bagel pancakes
lunch sandwich noon
dinner restaurant reservation table
groceries supermarket milk eggs bread
bar pub club cocktail drinks
reservation booked booking reserved table
charge charges cost costs price quote wants
pay paid owe owes send transfer
refund return returned money
bank account deposit balance
deposit downpayment security
landlord super owner tenant
roommate flatmate housemate
address street apt location directions
gate terminal boarding
hotel room check checkin
suitcase luggage bag baggage carryon
uber lyft taxi cab ride
drive driving ride road
gas fuel petrol
bus streetcar subway metro transit
license plate registration
boss manager supervisor
coworker colleague teammate
interview recruiter hiring
fired laid quit resigned
deadline due submit
homework assignment essay project
grade marks results score
presentation slides pitch deck
pitch investor investors fundraising raise
client customer
contract signed sign signature
sign signature signed
photo selfie portrait
camera lens
phone iphone cell screen
laptop macbook computer mac
charger cable adapter battery
printer print scan
app website site
update version release launch
crash crashed bug broken
password reset login
code otp verification verify pin
movie netflix show series episode
show series episode season
game match tournament
team players coach
practice training session
gym fitness weights
ski skiing snowboard slopes
swim swimming pool
camp camping tent canoe
park picnic
garden plants flowers
baby newborn pregnant
engaged engagement ring proposal
married wedding husband wife
divorce breakup split
died funeral passed death
hospital clinic nurse
blood results test
vaccine shot jab
glasses contacts eyes
haircut hair barber salon
shoes sneakers boots
jacket coat hoodie
shirt tshirt tee
dress outfit wear
size fits small medium large
gift present wrap
package parcel delivery shipped tracking
delivery delivered arrived
furniture desk chair table shelf
sofa couch loveseat
bed mattress
kitchen stove oven
washer dryer laundry
bathroom toilet shower
paint painting painter
electrician electric wiring
tools drill hammer
hardware tools paint
trash garbage recycling bins
cleaning cleaner clean
noise loud quiet
party bday celebration
halloween costume
santa christmas xmas
rainy rain umbrella
hot heat warm
cold freezing chilly
snow ski winter
tired exhausted sleepy
happy glad excited
sad down depressed
scared afraid nervous
love crush
secret private
joke meme funny
lost missing find
found spotted
stolen theft robbed
police cop cops
accident crash collision
lawyer court legal
vote election
church mosque temple
japan tokyo kyoto osaka japanese
france paris french
italy rome italian
spain barcelona madrid spanish
uk london england british
germany berlin german
mexico cancun mexican
canada toronto vancouver montreal canadian
early sooner
late delayed delay
cheap affordable deal
expensive pricey
guitar instrument
hurt pain injury
law legal lawyer attorney
visa passport immigration
`.trim().split("\n").map((l) => l.split(" "));

export const NEAR = new Map(); // word -> the words close to it
for (const g of CLOSE) for (const w of g) NEAR.set(w, [...new Set([...(NEAR.get(w) ?? []), ...g.filter((x) => x !== w)])]);

/** Forms of one word that share no beginning, or too little of it: whoever remembers "go" may have read "went", and whoever remembers "went" may have read "going". */
export const FORMS = new Map();
for (const g of `go went gone, buy bought, think thought, bring brought, catch caught, teach taught, tell told, say said, make made, come came, take took taken, give gave given, find found, leave left, feel felt, keep kept,
meet met, send sent, spend spent, lend lent, sleep slept, lose lost, pay paid, run ran, see saw seen, sell sold, know knew known, write wrote written, break broke broken, drive drove driven, eat ate eaten, drink drank drunk,
fall fell fallen, forget forgot forgotten, choose chose chosen, wake woke woken, wear wore worn, win won, steal stole stolen, fly flew flown, grow grew grown, throw threw thrown, hold held, stand stood, understand understood,
sit sat, begin began begun, sing sang sung, swim swam swum, ring rang rung, speak spoke spoken, freeze froze frozen, hide hid hidden, ride rode ridden, shake shook shaken, build built, hear heard, mean meant, lead led,
fight fought, stick stuck, hang hung, dig dug, shoot shot, draw drew drawn, get got gotten, do did done, child children, person people, foot feet, tooth teeth, man men, woman women, mouse mice, knife knives, wife wives`
  .split(/,\s*/).map((l) => l.split(" "))) {
  const [w] = g, all = [...g, w + (/(o|ch)$/.test(w) ? "es" : "s"), w + "ing", w.replace(/e$/, "") + "ing", w + w.at(-1) + "ing"]; // goes, going, leaving, running
  for (const x of all) FORMS.set(x, all.filter((y) => y !== x));
}

/** First names and family words that stand for each other. */
export const NAMES = new Map();
for (const g of `mom mum mommy mummy mother mama mami
dad father papa daddy pops
grandma granny grandmother nana nan gran
grandpa grandfather gramps granddad grandad
brother bro
sister sis
husband hubby
wife wifey
aunt auntie aunty
michael mike mikey
robert rob bob bobby robbie
william will bill billy liam
elizabeth liz lizzie beth betty eliza
katherine catherine kate katie kathy cathy
alexander alexandra alex sasha lexi
samuel samantha sam sammy
daniel danielle dan danny dani
matthew matt matty
christopher christine christina chris
nicholas nicole nick nicky
jonathan jon jonny
john johnny jack
joseph joe joey
joshua josh
james jim jimmy jamie
jennifer jen jenny
jessica jess jessie
rebecca becca becky
benjamin ben benny
thomas tom tommy
anthony tony
andrew andy drew
david dave davey
stephen steven steve stevie
stephanie steph
edward ed eddie ted
richard rick rich ricky dick
charles charlie chuck
patrick patricia pat
timothy tim
gregory greg
jeffrey jeff
margaret maggie meg peggy
victoria vicky tori
theodore theo ted
maximilian maxwell max
gabriel gabriella gabe gabby
zachary zach zack
natalie nat natasha
abigail abby
susan sue susie
deborah debbie deb
philip phil
kenneth ken kenny
ronald ron ronnie
lawrence larry
gerald gerry jerry
frederick fred freddie
vincent vince vinny
peter pete
isabella isabel bella izzy
valentina valerie val
jacob jake
lucas luke`.split("\n").map((l) => l.split(" "))) for (const w of g) NAMES.set(w, [...(NAMES.get(w) ?? []), ...g.filter((x) => x !== w)]);

export const CANON = new Map();
export const GROUP_OF = new Map();
for (const g of GROUPS) {
  for (const w of g) if (!CANON.has(w)) CANON.set(w, g[0]);
  if (!GROUP_OF.has(g[0])) GROUP_OF.set(g[0], [...new Set(g.filter((w) => !w.includes(" ")))]);
}

/** José -> Jose, Åkesson -> Akesson. Only Latin accents; other scripts keep their marks. */
export const fold = (s) => (/[^\x00-\x7f]/.test(s) ? s.normalize("NFD").replace(/[\u0300-\u036f]/g, "").normalize("NFC") : s);

/** Other ways to write the same word. Both sides say the same then, also one after the other: "i miss u" is "i miss you", and "omw" is "on my way". Only what is always that word and begins no longer one: "sat", "ty"
 *  and "hr" can be something else, and "pic" and "info" begin "pick" and "information". Those stand in GROUPS, behind the texts with the typed word itself. */
const SAME = new Map();
/** A word -> how else it is written. */
const WRITTEN = new Map();
/** Every way to write a word, so that it is lit there too: 2000 is also "2k". */
export const spellings = (w) => [w, ...(WRITTEN.get(w) ?? []), ...(/^[1-9]\d*00$/.test(w) && w >= 1000 ? [`${w / 1000}k`] : [])];
for (const g of `you: u
your: ur youre
are: r
tomorrow: tmrw tmr tmrow tmw tmoro tomoro tomorow tommorow tommorrow 2moro 2morrow 2mrw 2mro
tonight: tn tonite 2nite 2night
today: 2day tdy
night: nite
weekend: wknd wkend
weekends: wknds wkends
week: wk
weeks: wks
year: yr
years: yrs
hours: hrs
minutes: mins
seconds: secs
dollars: bucks dollar
euros: euro
2: two
3: three
4: four
5: five
6: six
7: seven
8: eight
9: nine
11: eleven
12: twelve
13: thirteen
14: fourteen
15: fifteen
16: sixteen
17: seventeen
18: eighteen
19: nineteen
20: twenty
30: thirty
40: forty fourty
50: fifty
60: sixty
70: seventy
80: eighty
90: ninety
3rd: third
4th: fourth
5th: fifth
6th: sixth
7th: seventh
8th: eighth
9th: ninth
10th: tenth
please: pls plz plse
thanks: thx thnx thanx tnx thks tks
because: cuz coz bcz bcoz becuz becoz
later: l8r
great: gr8
birthday: bday
birthdays: bdays
christmas: xmas
appointment: appt
appointments: appts
meeting: mtg
meetings: mtgs
message: msg
messages: msgs
homework: hw
package: pkg
packages: pkgs
account: acct
accounts: accts
tickets: tix
details: deets
people: ppl
about: abt
through: thru
though: tho
love: luv
sorry: sry soz
really: rly rlly
probably: prolly probly prbly
something: smth smthn
congratulations: congrats
ok: okay okey
color: colour
colors: colours
favorite: favourite
favorites: favourites
neighbor: neighbour
neighbors: neighbours
center: centre
theater: theatre
program: programme
license: licence
donut: doughnut
donuts: doughnuts
pajamas: pyjamas
yogurt: yoghurt
going to: gonna gunna
want to: wanna
got to: gotta
let me: lemme
give me: gimme
kind of: kinda
dont know: dunno
i dont know: idk
let me know: lmk
on my way: omw
happy birthday: hbd
a lot: alot`.split("\n")) { const [word, others] = g.split(": "); WRITTEN.set(word, others.split(" ")); for (const w of WRITTEN.get(word)) SAME.set(w, word); }

// Emoji and flags are words of their own. Chinese and Japanese have no spaces, so each character is one.
const WORD = /[\p{sc=Han}\p{sc=Hiragana}\p{sc=Katakana}]|\p{RI}{2}|\p{ExtPict}|(?:(?![\p{sc=Han}\p{sc=Hiragana}\p{sc=Katakana}])[\p{L}\p{N}#])+/gu;
const SIGN = { __proto__: null, $: "dollars", "€": "euros", "£": "pounds", "¥": "yen" };
export const CURRENCY = new Set(Object.values(SIGN));
WRITTEN.get("minutes").push("min"); WRITTEN.get("hours").push("hr"); // only behind a number, see below
/** Behind a number, written together or apart: "30min", "2 hrs", "2br". */
const UNITS = [[/^mins?$|^minutes?$/, "minutes"], [/^h$|^hrs?$|^hours?$/, "hours"], [/^secs?$|^seconds?$/, "seconds"], [/^days?$/, "days"], [/^wks?$|^weeks?$/, "weeks"], [/^months?$/, "months"], [/^yrs?$|^years?$/, "years"], [/^lbs?$|^pounds?$/, "pounds"], [/^br$|^bdrms?$|^bedrooms?$/, "bedroom"]];
const MEASURED = /(\d) ?((?<=\d)h|mins?|minutes?|hrs?|hours?|secs?|seconds?|days?|wks?|weeks?|months?|yrs?|years?|lbs?|pounds?|br|bdrms?|bedrooms?|kg|km|cm|ml|gb|tb|ppl|people|bucks|dollars?|percent)\b/g;
const unitOf = (w) => UNITS.find(([rx]) => rx.test(w))?.[1] ?? w;
/** An amount and a number say the same, however they are written: "$2,000", "2k" and "2000 bucks"; "7:00 PM" and "7pm"; "a hundred", "15%" and "15 percent". */
function numbers(s) {
  s = s.replace(/(\d)(?::00)? *([ap])\.?m\b\.?/g, "$1$2m").replace(/(\d),(?=\d{3}(?!\d))/g, "$1").replace(/(?<![\w.])(\d{1,3})(?:\.(\d))?k\b/g, (_, n, tenth = 0) => n * 1000 + tenth * 100);
  if (/[$€£¥%]/.test(s)) s = s.replace(/([$€£¥]) ?(\d+(?:\.\d+)?)/g, (_, sign, n) => ` ${n} ${SIGN[sign]} `).replace(/(\d) ?([$€£¥])/g, (_, n, sign) => `${n} ${SIGN[sign]} `).replace(/(\d) ?%/g, "$1 percent ");
  return s.replace(MEASURED, (_, n, unit) => `${n} ${unitOf(unit)}`);
}
const HUNDREDS = /(?<![\w-])(a|one|two|three|four|five|six|seven|eight|nine|\d+) (hundred|thousand)\b/g;
/** "l'adresse" is the word adresse with an article, but "that's" is one word. */
const ARTICLE = /(?<![\p{L}\p{N}'\u2019])((?:[cdjlmnst]|qu)['\u2019])(?=[aeiouyhàâäæéèêëîïôöœùûü])/gu;

export function tokens(text) {
  let s = String(text).toLowerCase();
  if (/['\u2019]/.test(s)) s = s.replace(ARTICLE, "$1 ").replace(/['\u2019]/g, "");
  if (s.includes("hundred") || s.includes("thousand")) s = s.replace(HUNDREDS, (_, n, much) => (SAME.get(n) ?? (n > 0 ? n : 1)) * (much === "hundred" ? 100 : 1000));
  if (/\d/.test(s)) s = numbers(s);
  if (s.includes("appt")) s = s.replace(/(, ?)appt\.? ?#?(?=\d)/g, "$1apt "); // "218 rue des Érables, appt 6"
  if (s.includes("w/")) s = s.replace(/(?<![\w/.])w\/(o\b)?/g, (_, o) => (o ? " without " : " with "));
  if (s.includes("-")) s = s.replace(/(?<![\w-])(wi(?=-fi)|b(?=-day)|x(?=-mas)|u)-(?=[a-z]{2})/g, "$1"); // wi-fi, b-day, u-haul. But "shirt" is also in a t-shirt
  const words = (/[^\x00-\x7f]/.test(s) ? fold(s).match(WORD) : s.match(/[a-z0-9#]+/g)) || [];
  let more = false; // "omw" is three words
  for (let i = 0; i < words.length; i++) { const w = words.length > 1 || words[i].length > 1 ? SAME.get(words[i]) : undefined; if (w) { words[i] = w; more ||= w.includes(" "); } } // one letter alone only begins a word
  return more ? words.join(" ").split(" ") : words;
}

export const digits = (s) => s.replace(/\D/g, "").replace(/^1(?=\d{10}$)/, "");

export function stem(w) {
  if (w.length <= 4) return w;
  for (const s of ["ing", "ed", "es", "s"]) if (w.endsWith(s) && w.length - s.length >= 3) {
    const root = w.slice(0, -s.length);
    return s.length > 2 || s === "ed" ? root.replace(/([bdgmnprt])\1$/, "$1") : root; // dripping, planned
  }
  return w;
}

/** The first word of its group, for a word that is another one of them. */
export const headOf = (w) => { const h = CANON.get(w) ?? CANON.get(stem(w)); return h === w ? undefined : h; };
/** A flight and a postal code are found without their space. */
export const numbersIn = (text) => (/\d/.test(text) && text.match(/\b[A-Z]{2} \d{2,4}\b|\b[A-Za-z]\d[A-Za-z][ -]\d[A-Za-z]\d\b/g)?.map((n) => n.replace(/[ -]/, "").toLowerCase())) || [];
export const aux = (text) => [...new Set([...tokens(text).map(headOf).filter(Boolean), ...numbersIn(text)])];

export const STOP = new Set(("a an the and or but of to for on at by it is was be been what whats which who whom when where why how " +
  "that this these those did do does had have has i me my mine we us our you your u he she they them their his her him " +
  "send sent sending said say says tell told text texts texted message messages messaged msg msgs about with from in again find show search " +
  "remember thing something some any one there can could would should will just like get got know think talked mentioned " +
  "mention asked ask gave give shared share all time back re are were am if so up out into over then than its im ive dont " +
  "much many long want wanted wants make made see saw go going went s").split(" "));

/** Words that keep a talk going and say nothing: "1 sec", "lol ok let me look". */
const TALK = new Set("ok k kk sec second seconds minute min minutes moment look looking check checking brb yes yea yeah yep yup no nope nah sure maybe hm hmm hmmm lol lmao haha hahaha omg oh ah wait hold hang nice cool great thanks ty np sorry".split(" "));
export const talks = (words) => words.every((w) => STOP.has(w) || TALK.has(w) || /^(?:\d{1,2}|\p{ExtPict})$/u.test(w));

// An address that somebody typed, for the list of locations: "12 main st", "48 Thistledew Lane, Toronto". KIND.address also takes "2 min drive" for one;
// here a number needs a name before its street word. A street word that is also a common one ("way", "place") takes fewer words for a name.
const NO_NAME = "min|mins|minute|minutes|hour|hours|hr|hrs|h|days?|weeks?|months?|years?|yrs?|miles?|kms?|k|m|ft|feet|steps|blocks?|dollars?|bucks|cad|usd|percent|people|ppl|guys|girls|friends|times?|x|am|pm|of|the|a|an|to|for|and|or|in|on|at|is|it|its|i|im|you|u|we|he|she|they|my|your|more|left|right|turn|near|by|from|with|outside|around|behind|before|after|down|up|off|past|between|across|along|via|pack|pieces|items|things|questions|texts|messages";
const PLAIN_WORD = "tests?|stars?|bed|beds|bedrooms?|best|good|great|nice|new|old|big|other|diff|different|full|free|hot|long|short|this|that|these|those|one|two|three|our|their|his|her|all|some|any|no|not|really|very|so|just|bad|first|last|next|only|same|whole|ne|nw|se|sw|\\p{L}+(?:ing|ed)";
const SURE = "st|street|ave|avenue|rd|road|blvd|boulevard|ln|lane|cres|crescent|pkwy|parkway|hwy|highway|terrace|ter", MAYBE = "dr|drive|way|ct|court|pl|place|circle|cir|sq|square|trail|trl|gate|grove|gardens|quay|row|heights|hts|path|hill";
const named = (not) => `(?:avenue\\s+(?=road|rd)|(?:(?:st|ste|mt)\\.?\\s+)?(?!(?:${NO_NAME}|${STREET}${not})(?![\\p{L}\\p{N}'’]))\\p{L}[\\p{L}\\p{N}'’.-]${not ? "+" : "*"}\\s+|\\d{1,3}(?:st|nd|rd|th)\\s+)`;
const TYPED_ADDRESS = new RegExp(`(?<![\\p{L}\\p{N}#$€£./:-])\\d{1,5}[a-z]?(?:-\\d{1,5})?,?\\s+(?:${named("")}{1,4}(?:${SURE})|${named(`|${PLAIN_WORD}`)}{1,3}(?:${MAYBE}))\\b\\.?(?:\\s+(?:north|south|east|west|n|s|e|w|ne|nw|se|sw)\\b\\.?)?`
  + `(?:,?\\s*(?:apt|unit|suite|ste|floor|#)\\.?\\s*#?\\s*[\\p{N}]+[a-z]?\\b)?`, "iu");
const RUE = /(?<![\p{L}\p{N}])\d{1,5}(?:\s*(?:bis|ter))?,?\s+(?:rue|chemin|allée|calle)\s+(?:(?:de|du|des|la|le|les|l|d)['’\s]+)*[\p{L}][\p{L}'’-]+(?:\s+[\p{Lu}][\p{L}'’-]+)*/iu, HAN_STREET = /[\p{sc=Han}]{2,12}(?:路|街|道|巷)\s?\d+\s?号/u;
/** What follows an address and belongs to it: ", Toronto, ON H0H 0H0". A name with a small letter ends it: "12 Main St and then left". */
const TOWN = /^(?:,?\s+(?:\p{Lu}[\p{Ll}'’-]+)(?:\s+\p{Lu}[\p{Ll}'’-]+){0,2})?(?:,?\s+[A-Z]{2}\b)?(?:,?\s+(?:[A-Z]\d[A-Z]\s?\d[A-Z]\d|\d{5}(?:-\d{4})?)\b)?/u;
/** Every address has both, a number before a space and a word for a street, and few other texts do: to look for them first is a tenth of the work. */
const NUMBER = /\d\S{0,4}\s|号/, ROAD = new RegExp(`\\s(?:${SURE}|${MAYBE}|rue|chemin|allée|calle)\\b|号`, "iu");
export function addressIn(text) {
  if (!NUMBER.test(text) || !ROAD.test(text)) return "";
  const hit = TYPED_ADDRESS.exec(text) ?? RUE.exec(text) ?? HAN_STREET.exec(text);
  if (!hit) return "";
  const town = /(?<!\b\w{1,4})\.$/.test(hit[0]) ? "" : TOWN.exec(text.slice(hit.index + hit[0].length))?.[0] ?? "";
  return (hit[0] + town).replace(/\s+/g, " ").replace(/[\s.,]+$/, "");
}

export const KIND_WORDS = { __proto__: null,
  address: KIND.address, addy: KIND.address, where: KIND.address, location: KIND.address, postal: KIND.address,
  place: KIND.address, park: KIND.address, parking: KIND.address,
  phone: KIND.phone, cell: KIND.phone, number: KIND.phone | KIND.code, digits: KIND.phone,
  email: KIND.email,
  price: KIND.money, cost: KIND.money, paid: KIND.money, owe: KIND.money, owed: KIND.money, money: KIND.money,
  much: KIND.money, rent: KIND.money, split: KIND.money, paying: KIND.money, pay: KIND.money,
  password: KIND.code, passcode: KIND.code, pw: KIND.code, pin: KIND.code, code: KIND.code, wifi: KIND.code,
  login: KIND.code, combination: KIND.code, combo: KIND.code, buzzer: KIND.code, plate: KIND.code,
  flight: KIND.flight | KIND.time, land: KIND.time | KIND.flight, landing: KIND.time | KIND.flight,
  when: KIND.time | KIND.date, time: KIND.time, date: KIND.date, day: KIND.date,
};

/** What kind of thing a word asks for, and how surely. */
export const TYPE_WORDS = Object.create(null); // "constructor" is a word too
for (const [type, worth, words] of [
  ["link", 1.5, "link links url urls website webpage site article tweet reel tiktok playlist"], ["link", 0.8, "video videos vid clip song recipe airbnb listing map booking blog post zoom page"],
  ["photo", 1.5, "photo photos pic pics picture pictures image images selfie selfies screenshot screenshots snap snapshot"], ["photo", 0.8, "receipt whiteboard scan video videos vid clip meme"],
  ["file", 1.5, "file files attachment attachments pdf pdfs document documents docs spreadsheet excel deck slides powerpoint presentation"],
  ["file", 0.8, "doc contract lease resume cv manual form invoice certificate letter plan scan agreement statement report sheet draft receipt itinerary ticket"],
]) for (const w of words.split(" ")) (TYPE_WORDS[w] ??= {})[type] = worth;

// How people ask without a "?". "what a sunset", "when i get home" and "did it!" ask nothing.
const WHO = "(?:you|u|ya|i|we|he|she|they|it|this|that|there|these|those|the|some(?:one|body)|any(?:one|body)?|every(?:one|body|thing)|ur|your|my|our)\\b";
const ASKS = new RegExp(`^(?:(?:hey+|hi+|hello|yo+|ok|okay|so+|and|but|wait+|also|sorry|btw|omg|lol|u+m+|u+h+|h+m+|oh|well|actually|anyways?|again|bro|bruh|dude|man|babe|guys|mom|dad|random|quick|question|then|like|pls|plz|please)[\\s,:;-]+){0,4}(?:` + [
  "what(?:['’]?s|['’]?re|cha)?\\b(?!\\s+(?:an?|i)\\b)", "where(?:['’]?s|['’]?re)?\\b(?!\\s+i\\b)", "how(?:['’]?s|['’]?re|['’]?d)?\\b(?!\\s+(?:dare|nice|cute|funny|sweet|cool|sad|lovely|rude|beautiful|i)\\b)",
  "when(?:['’]?s\\b|\\s+(?:is|are|r|was|were|do|does|did|can|could|will|would|should|am|to|exactly|works?|and)\\b|\\s*$)", "who(?:['’]?s|['’]re)?\\b(?!\\s+(?:knows|cares)\\b)", "which\\b(?!\\s+(?:is|means|was|i)\\b)", "whose\\b", "why\\b(?!\\s+i\\b)",
  "any(?:one|body)\\b", "any\\s+(?:ideas?|chance|updates?|news|luck|plans|word|recs?|recommendations?|suggestions?|good|thoughts|more|of\\s+you)\\b", `(?:can|could|would|will|should|shall|may)\\s+(?!(?:you|u|ya)\\s+(?:even\\s+)?(?:believe|imagine)\\b)${WHO}`, "do\\s+(?:you|u|ya|i|we|they|any(?:one|body))\\b",
  `(?:does|did|doesn['’]?t|didn['’]?t)\\s+(?!it\\s*(?:[!.]|$)|(?:you|u|ya)\\s+(?:hear|know)\\s+(?!about\\b|from\\b|back\\b|any|if\\b|wh|how\\b)|i\\s+(?:tell|mention)\\b)${WHO}`, `(?:is|are|r|am|was|were|isn['’]?t|aren['’]?t|wasn['’]?t)\\s+(?!the\\s+(?:best|worst|most)\\b)${WHO}`, "(?:have|has|had|haven['’]?t)\\s+(?:you|u|ya|we|they|he|she|i|any(?:one|body))\\b",
  "(?:you|u)\\s+(?:up|free|home|around|there|good|ok|okay|coming|awake|busy|down|ready|still\\s+(?:up|coming|awake|there|free|home|around|down|going|want|need|have|got))\\b", "wanna\\b", "(?:want|need)\\s+(?:anything|something|me\\s+to)\\b",
  "(?:remind|tell|send|text|give|show)\\s+(?:me|us)\\b(?!\\s+to\\b)", "know\\s+(?:where|what|when|who|how|which|any|if)\\b",
].join("|") + ")", "i");
/** "text me at 416 555 0134 this is my new number" asks for something and tells a lot more. */
const gives = (part) => /\b(?:tell|send|text|give|show)\s+(?:me|us)\b/i.test(part) && (/\d(?:[\s().-]*\d){3}/.test(part) || !!addressIn(part));
/** Does a text only ask? "spare key?? im outside" does. "did you get it? the code is 4417" also tells something. */
export function isQuestion(text) {
  let t = text.trim(), asks = false, tells = "";
  if (!/[?？؟]/.test(t) && !ASKS.test(t)) return false;
  if (/:\/\/|www\./.test(t)) t = t.split(/(\s+)/).map((w) => (/:\/\/|www\./.test(w) ? "1" : w)).join(""); // a link says something, and the "?" in it asks nothing. Word by word: 20,000 signs without a space take no time
  // In "my flight lands at 6:40, can you grab me?" only the end asks.
  const parts = t.match(/[^.!?？؟\n]*[.!?？؟\n]*/g).flatMap((p) => (/,.*[?？؟]/.test(p) ? p.split(/,(?!\d)/) : p));
  for (const part of parts) if (/[?？؟]/.test(part) || (ASKS.test(part.trim()) && !gives(part))) asks = true; else tells += ` ${part}`;
  return asks && !/\d/.test(tells) && (tells.match(/[\p{L}'’]+/gu)?.length ?? 0) < 4;
}

/** Who writes this has not got it: "i forgot the locker code", "still need the wifi password". */
const LACKS = /(?<!n['’]?t )\bneed\b|\b(?:forgot|forget|blank(?:ing|ed)?|idk|dunno|wonder(?:ing)?|looking for|no (?:idea|clue)|(?:can(?:no|['’])?t|do(?:n['’]?| no)t) (?:find|remember|recall|have|know|see)|ask(?:s|ed|ing) (?:me |us )?(?:about|if|what|where|when|who|how|why))\b/i;
/** Who writes this wants to have it, or to know it: "lmk the gate code", "still waiting on the invoice", "you never told me the address". */
const BEGS = new RegExp("\\b(?:" + [
  "lmk", "let (?:me|us) know", "gimme", "hit me (?:up )?with", "(?:trying|tryna|try) (?:to )?(?:find|remember|recall|figure)", "curious", "waiting (?:on|for)", "(?:u|you|ya|he|she|they) never (?:told|gave|sent|said)", "never (?:got|heard)",
  "(?:didn|haven|hasn)['’]?t (?:get|got|gotten|tell|told|send|sent|hear|heard|give|given)", "(?:need|want|gotta|meant|meaning|wanted) to (?:ask|know|find out)", "could use", "forgett?ing", "slipped my mind", "(?:question|q) (?:about|on)",
  "(?:can(?:no|['’])?t|cannot|couldn['’]?t|do(?:n['’]?| no)t) (?:find|remember|recall|think of|see)",
].join("|") + ")\\b", "i");
/** And this only at the beginning: "u got the address", "drop the pin". But "ill tell the others" and "you have a great weekend" ask nothing. */
const BEGIN = /^(?:(?:hey+|hi|yo+|ok|okay|so|and|but|wait|also|sorry|btw|omg|lol|um+|oh|well|quick|pls|please|plz|just|bro|dude|babe|mom|dad)[\s,:;-]+){0,4}(?:(?:you|u|ya)\s+(?:still\s+)?(?:(?:got|have)\s+(?:the|ur|your|that|any|my|his|her)|(?:know|remember)\s+(?:the|ur|your|that|his|her))\b|(?:send|drop|shoot|forward|resend|text|give|show)\s+(?:me|us|over|the|ur|your|that)\b|(?:would\s+(?:you|u)\s+)?mind\s+\w+ing\b)/i;
const PLEASE = new Set(["pls", "plz", "please", "asap"]);
/** Words that say nothing about a thing. "is" and "it" are not here: "it was the tiramisu" says a lot. */
const QUIET = new Set(("ok hey hi hello yo wait lol haha hahaha again please btw sorry omg um uh hmm oh well actually dude bro guys still totally really also asap now right thing thanks though " +
  "need know forgot forget remember blanking wondering looking find idea clue let help cant dont you i im we me us the a an my your our his her their about of for on in at with and to from so").split(" "));
/** "sorry, cottage how much" */
const LAST = /\b(?:what|where|when|who|which|why|how(?: (?:much|many|long|far|old|big))?)(?: (?:again|tho|though|pls|please|lol|btw))*\s*[.!]*$/i;
const asking = (part) => /[?？؟]/.test(part) || (ASKS.test(part.trim()) && !gives(part)) || LAST.test(part), sentences = (text) => text.split(/(?<=[.!?？؟\n])(?![.!?？؟])|,|\bbut\b/i);
/** Is there a question in it at all, or does it say that something is missing? */
export const asksAny = (text) => /[?？؟]/.test(text) || LACKS.test(text) || BEGS.test(text) || /\b(?:pls|plz|please|asap)\b/i.test(text) || sentences(text).some((part) => asking(part) || BEGIN.test(part.trim()));
/** Does a text only ask about these words? "spare key?? im outside" does, whatever else it tells. Each sentence with one of them asks, or says nothing about them, and no other sentence has a number or a link:
 *  that could be the answer. */
export function asksAbout(text, typed) {
  let asks = false, some = false;
  for (const part of sentences(text)) {
    const words = tokens(part), mine = words.some(typed), more = words.filter((w) => !typed(w) && !QUIET.has(w));
    const at = words.findIndex(typed), needs = at > 0 && words.slice(Math.max(0, at - 2), at).includes("need"); // "need ur passport number for the booking"
    const begs = mine && !/\d|:\/\//.test(part) && more.filter((w) => !STOP.has(w)).length < 4 && (BEGS.test(part) || BEGIN.test(part.trim()) || words.some((w, k) => PLEASE.has(w) && k > 0 && typed(words[k - 1]) && !typed(w)));
    const question = /[?？؟]/.test(part) || needs || begs || LAST.test(part) || (ASKS.test(part.trim()) && !gives(part) && (!mine || more.filter((w) => !STOP.has(w)).length < 5)); // "how to fix a leaking kitchen tap in 5 minutes" has no "?" and says a lot
    if (!question && (mine ? more.length > 0 && !/\bask(?:s|ed|ing)\b/i.test(part) : /\d|:\/\//.test(part))) return false;
    asks ||= question || LACKS.test(part); some ||= mine;
  }
  return asks && some;
}
