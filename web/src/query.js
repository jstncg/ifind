import { tokens, digits, CURRENCY, STOP, KIND, KIND_WORDS, TYPE_WORDS, NAMES } from "./lexicon.js";

const MONTHS = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"];
const ABBR = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];
const WEEKDAYS = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"];
const SEASONS = { __proto__: null, winter: [12, 3], spring: [3, 3], summer: [6, 3], fall: [9, 3], autumn: [9, 3] };
const AMBIGUOUS = new Set(["may", "march", "mar", "jan", "jun", "aug", "sep", "oct", "nov", "dec"]);
const ANCHORS = new Set(["in", "last", "this", "early", "late", "mid", "during", "around", "since", "before", "after", "back"]);
const NUMBERS = { __proto__: null, a: 1, an: 1, one: 1, two: 2, couple: 2, few: 3, three: 3, four: 4, five: 5, six: 6, seven: 7, eight: 8, nine: 9, ten: 10, twelve: 12 };
const DAY = 86400000, HOUR = 3600000;
const UNITS = { __proto__: null, wk: "week", wknd: "weekend", wkend: "weekend", mo: "month", mth: "month", yr: "year", hr: "hour" }; // as people type them
/** Which third of a month, a season or a year: "late august", "end of last year". And which week: "the first week of may". */
const THIRD = { __proto__: null, early: 0, start: 0, beginning: 0, mid: 1, middle: 1, late: 2, end: 2 }, WEEK = { __proto__: null, first: 0, "1st": 0, second: 1, "2nd": 1, third: 2, "3rd": 2, last: -1 };
/** From which hour of a day to which. */
const HOURS = { __proto__: null, morning: [4, 12], afternoon: [12, 18], evening: [17, 24], night: [18, 29] };
const DAYS = { __proto__: null, sun: 0, mon: 1, tue: 2, tues: 2, wed: 3, weds: 3, thu: 4, thur: 4, thurs: 4, fri: 5, sat: 6 };
// Month and day. Easter and the like move, so they are not here.
const HOLIDAYS = { __proto__: null, christmas: [12, 25], xmas: [12, 25], halloween: [10, 31], valentines: [2, 14], thanksgiving: [11, 26], nye: [12, 31], newyears: [1, 1] };

const TIMES = [...MONTHS, ...WEEKDAYS, "yesterday", "weekend", "summer", "winter", "spring", "christmas", "halloween", "thanksgiving", "valentines"].filter((w) => w.length > 5);
const monthOf = (t) => (MONTHS.indexOf(t) + 1) || (ABBR.indexOf(t) + 1) || (t === "sept" ? 9 : 0);
// Days are the days of this Mac's own time zone.
const at = (y, m, d = 1) => +new Date(y, m - 1, d);
const monthRange = (y, m, span = 1) => ({ start: at(y, m), end: at(y, m + span) });
const dayOf = (t, plus = 0) => { const d = new Date(t); return +new Date(d.getFullYear(), d.getMonth(), d.getDate() + plus); };

/** The address of a site, a link, a number or a code: whoever types one looks for exactly that, not for what only means something like it. */
const EXACT = /^(\S*[\p{L}\d]\.\p{L}{2,}\S*|\S*[@/\d]\S*|[\d\s().+:/-]+)$/u;

/** The words of a name. Of an email only what is before the @, or "airbnb.com" would be everyone with a .com address. */
export const nameParts = (a) => (/\p{L}/u.test(a) ? tokens(a.split("@")[0]) : []);

/**
 * people: names of people and chats. aliases: name -> [nickname, phone, email, ...]. groups: which names are group titles.
 * times: false reads a time as the words that it is: "today" is a word too.
 * isWord / startsWord / near: is this term a word in the texts; does a word in the texts start with it; is this name part one typo away.
 */
export function parseQuery(input, { people = [], aliases = {}, groups = new Set(), isWord = () => true, startsWord = () => true, near = () => false, common = isWord, now = Date.now(), times = true } = {}) {
  const phrases = [];
  const matchedPeople = [];
  const said = []; // words read as a person or a date: a text can also just say them
  const guessed = new Set(); // people that a word only may mean: it begins their name, is nearly their name, or stands in the title of a group
  const who = [], numbers = []; // for each word the people whose name it can be, and the phone numbers with theirs
  const addPerson = (name, i) => { if (!matchedPeople.includes(name)) matchedPeople.push(name); if (i >= 0) (who[i] ??= new Set()).add(name); };
  let rest = String(input).replace(/["\u201C\u201D]([^"\u201C\u201D]+)["\u201C\u201D]/g, (_, p) => { phrases.push(p.toLowerCase()); return " "; });
  // A phone number, in any format or in part: find whose it is. If nobody's, look for it written in a text.
  rest = rest.replace(/(?<![\p{L}\d])[+(]*\d[\d\s().-]*\d(?![\p{L}\d])/gu, (run) => {
    const key = digits(run).replace(/^0(?=\d{8})/, "");
    if (key.length < 4 || (key.length < 6 && isWord(key))) return run;
    const owners = people.filter((name) => [name, ...(aliases[name] ?? [])].some((a) => !/[\p{L}@]/u.test(a) && digits(a).includes(key)));
    owners.forEach((name) => addPerson(name));
    if (owners.length) numbers.push({ word: key, who: new Set(owners) });
    if (owners.length && isWord(key)) said.push(key);
    return owners.length ? " " : isWord(key) ? ` ${key} ` : run;
  });
  // 10/12, 10/12/25 and 2025-10-12 are dates; as words they would fall apart.
  if (times) rest = rest.replace(/(?<![\d/])(\d{4})-(\d{1,2})-(\d{1,2})(?![\d/])/g, (_, y, m, d) => ` ${ABBR[m - 1] ?? ""} ${+d} ${y} `)
    .replace(/(?<![\d/])(\d{1,2})\/(\d{1,2})(?:\/(\d{2}|\d{4}))?(?![\d/])/g, (all, m, d, y) => (ABBR[m - 1] && d >= 1 && d <= 31 ? ` ${ABBR[m - 1]} ${+d} ${y ? (y.length === 2 ? `20${y}` : y) : ""} ` : all));
  rest = rest.replace(/(?<![\p{L}\d.-])x\.com(?![\p{L}\d])/giu, " twitter "); // one site with two addresses, and the letter x alone is no search
  rest = rest.replace(/\S*(?:youtube\.com\/(?:watch\?\S*?v=|shorts\/|live\/)|youtu\.be\/)([\w-]{6,})\S*/gi, " $1 "); // of a link to a video only the video counts: it has several addresses
  rest = rest.replace(/[?&](si|s|t|ref|source|feature|igshid|igsh|fbclid|utm_\w+)=[^\s&#]*/gi, " "); // what an app adds to a copied link to see who shared it
  const toks = tokens(rest);
  const used = new Set();
  const names = people.flatMap((name) => [name, ...(aliases[name] ?? [])].map((a) => [name, nameParts(a)]).filter(([, parts]) => parts.length));
  // "febuary", "chrismas": a word that nobody wrote, one slip away from the name of a time.
  const dates = toks.map((t) => (t.length > 5 && !isWord(t) ? TIMES.find((w) => near(t, w)) ?? t : t));
  const dated = new Set(), time = parseDate(dates, dated, now, (t) => names.some(([, parts]) => parts.includes(t)), rest), range = times ? time : null;
  if (times) for (const i of dated) used.add(i);
  toks.forEach((t, i) => { if (used.has(i) && !STOP.has(t)) said.push(dates[i]); });
  const joined = ` ${toks.join(" ")} `;
  let direction = null;
  if (/ i (sent|said|told|texted|gave|asked) /.test(joined)) direction = "fromMe";
  else if (/ (sent|told|texted|gave|asked|send) me /.test(joined)) direction = "toMe";

  else if (/ i (?!(want|need|can|could|should) )/.test(joined)) direction = "maybeMe"; // "when i forgot", "the time i asked"

  toks.forEach((t, i) => {
    // "will" is a small word, but in "photos from will" it is a person. One Chinese character can be a name.
    const called = STOP.has(t) && !/^(the|an?|my|your|our|his|her|their|this|that|all|me|you|it|us)$/.test(t) ? names.filter(([name, parts]) => parts[0] === t && !groups.has(name)) : [];
    const asked = called.length && /^(from|with|by)$/.test(toks[i - 1] ?? "");
    if (called.length) who[i] = new Set(called.map(([name]) => name));
    if (used.has(i) || (t.length < 2 && t <= "\x7f") || (STOP.has(t) && !asked)) return;
    const base = t.endsWith("s") && t.length > 3 ? t.slice(0, -1) : t;
    const whole = (name, parts) => parts[0] === t || parts[0] === base || ((t.length > 2 || t > "\x7f" || groups.has(name)) && parts.slice(1).includes(t)); // "nl" is also the group Trucks NL
    let found = names.filter(([name, parts]) => whole(name, parts));
    // Half-typed or misspelled names, but only when the term is not a word (or, for typos, the start of a word) people wrote.
    // "mother" is the contact Mom, "Mike" may be Michael. A family word is also an ordinary word, so the texts are searched for it as well.
    // A group with "Theo" in its title does not stand for Theodore Park.
    const nobody = found.every(([name]) => groups.has(name)), other = nobody ? NAMES.get(t) ?? NAMES.get(base) : null;
    if (other) {
      const them = names.filter(([name, parts]) => other.includes(parts[0]) && !(found.length && groups.has(name)));
      for (const [name] of them) addPerson(name, i);
      if (them.some(([name]) => !groups.has(name))) { used.add(i); said.push(t); return; }
    }
    const sure = !nobody;
    // "dimi" is Dimitrios, also when friends write "dimi" in their texts, but "car" is not Carl. Beside a Chris a Christopher counts too: what he wrote about it stands with the others.
    const short = t.length < 3 ? [] : names.filter(([name, parts]) => !(found.length && groups.has(name)) && parts.some((p) => p !== t && p.startsWith(t)) && !common(t, name));
    if (nobody) found = [...found, ...short]; else for (const [name] of short) if (!groups.has(name)) (who[i] ??= new Set()).add(name);
    if (!found.length && t.length >= 4 && !startsWord(t)) found = names.filter(([, parts]) => parts.some((p) => p.length >= 4 && near(t, p)));
    for (const [name, parts] of found) {
      if (!matchedPeople.includes(name) && (!sure || groups.has(name))) guessed.add(name); else if (sure && !groups.has(name)) guessed.delete(name);
      addPerson(name, i);
      // A group title's words are ordinary words too: keep searching the texts for them. And so is a word alone that is only nearly a name: "marks" is not just Mark.
      if (!groups.has(name) && (toks.length > 1 || parts.some((p) => p.startsWith(t)))) used.add(i);
    }
    if (used.has(i)) said.push(t);
  });

  // "book club last sunday": the whole name of a group and a time, and nothing else. Then its words name the chat, and are nothing to find.
  if (range) for (const name of matchedPeople.filter((n) => groups.has(n))) {
    const title = nameParts(name).filter((p) => /[\p{L}\d]/u.test(p)), its = toks.map((t, i) => i).filter((i) => !used.has(i) && title.includes(toks[i]));
    if (title.length && title.every((p) => toks.includes(p)) && toks.every((t, i) => used.has(i) || STOP.has(t) || its.includes(i))) { its.forEach((i) => { used.add(i); said.push(toks[i]); }); guessed.delete(name); }
  }

  let kinds = 0;
  const types = {}; // what kind of thing it asks for: { photo: 1.5 }
  const left = toks.filter((t, i) => !used.has(i));
  for (const t of left) {
    if (KIND_WORDS[t]) kinds |= KIND_WORDS[t];
    for (const [type, worth] of Object.entries(TYPE_WORDS[t] ?? {})) types[type] = Math.max(types[type] ?? 0, worth);
  }
  if (left.includes("email")) kinds &= ~KIND.address; // an "email address" is no address, and a "phone number" no code
  if (kinds & KIND.phone && left.some((t) => t === "phone" || t === "cell")) kinds &= ~KIND.code;
  const small = (t) => STOP.has(t) || (t.length < 2 && !/^\d+$/.test(t) && t <= "\x7f");
  const exact = EXACT.test(String(input).trim()) || (toks.length === 1 && /\d/.test(toks[0])); // "7 pm" is one word too
  let terms = left.filter((t) => !small(t) && !(exact && CURRENCY.has(t))); // "$45": first who says dollars, and then also "he wants 45 for it"
  // Small words ("and", "the") are noise beside real ones, but alone they are the search.
  const alone = !terms.length && !matchedPeople.length && !range && !phrases.length;
  if (alone) terms = left;
  // The last word may still be on its way: "an" is also "and" and "android", "ma" is also Maya.
  const last = toks.length && !used.has(toks.length - 1) ? toks[toks.length - 1] : null;
  const typing = terms.includes(last) ? last : null;
  const half = typing?.length >= 2 && !(STOP.has(typing) && toks.length > 1); // "when does the" does not ask for Theo
  for (const [name, parts] of names) {
    if (half && parts.some((p) => p.startsWith(typing)) && !matchedPeople.includes(name)) guessed.add(name);
    if (half && parts.some((p) => p.startsWith(typing))) addPerson(name, isWord(typing) ? -1 : toks.length - 1); // but "the" does not stand for what Theo wrote
    else if (alone && terms.some((t) => t.length >= 2 && parts[0] === t)) addPerson(name);
  }
  // Only punctuation or symbols ("??", ":)"): look for exactly that.
  if (alone && !terms.length && String(input).trim()) phrases.push(String(input).trim().toLowerCase());
  // The "from" of "from maya" is part of the name, and the "in" of "in march" of the date. And "show me the texts from maya about the car" asks for texts: only maya and car are something to find.
  const known = (i) => !!who[i] || dated.has(i), quiet = toks.map((t, i) => (STOP.has(t) && !!who[i - 1] && !!who[i + 1]) || (known(i + 1) && /^(from|with|by|to|in)$/.test(t)) || (times ? dated.has(i) && STOP.has(t) && t !== "this" : (dated.has(i) || dated.has(i + 1)) && /^(in|on|at|from|since|of|the)$/.test(t))), isList = (t) => /^(texts?|messages?|msgs?)$/.test(t);
  let asks = toks.findIndex((t) => isList(t) || !STOP.has(t));
  if (isList(toks[asks]) && (quiet[asks + 1] || toks[asks + 1] === "about")) while (known(asks + 1) || quiet[asks + 1] || toks[asks + 1] === "about") asks++;
  else asks = -1;
  if (asks === toks.length - 1 && !known(asks)) asks = -1; // "texts about" is not finished
  if (asks >= 0) toks.forEach((t, i) => { if (!known(i) && (i <= asks || (terms.length && !terms.includes(t)))) quiet[i] = true; });
  // Each word to find, with the people whose name it can be, and whether it belongs to the date.
  const read = [...numbers, ...toks.map((word, i) => ({ word, who: who[i], when: times && dated.has(i) })).filter((r, i) => !quiet[i])];
  // The time has a name ("march", "taxes 2025"), so a text of another time can say it too. "last week" and "in 2025" mean these days alone.
  const timed = (test) => [...dated].some((i) => test(dates[i])), month = timed(monthOf) || !!range?.named || (timed((t) => SEASONS[t] || /^20\d\d$/.test(t)) && !timed((t) => ANCHORS.has(t)));
  // What is asked without who and when: the search by meaning gets only this.
  const about = toks.filter((t, i) => !used.has(i) && !(asks >= 0 && quiet[i])).join(" ");
  return { raw: input, sure: matchedPeople.filter((name) => !guessed.has(name)), read, exact, about: about.length > 2 && terms.length && !exact ? about : "", terms, phrases, people: matchedPeople, range, month, kinds, types, direction, said, typing, hint: typing ? null : last };
}

/** Reads a date in the words, marks them as used. "last" looks back from today; a month or a day with no year is the last one that was. named: the time has a name that a text of another time can say too. */
function parseDate(toks, used, now, isName, typed) {
  const today = new Date(now), year = today.getFullYear(), month = today.getMonth() + 1, tomorrow = dayOf(now, 1);
  let range = null, mode = null, first = null, inYear = null, open = false; // "june last year", "last year in june": the year that was said, and whether what was found has none of its own
  const number = (t) => (/^\d{1,3}$/.test(t ?? "") ? Number(t) : NUMBERS[t] ?? 0);
  const dayNumber = (t) => { const m = /^(\d{1,2})(?:st|nd|rd|th)?$/.exec(t ?? ""); return m && m[1] >= 1 && m[1] <= 31 ? Number(m[1]) : 0; };
  const isYear = (t) => /^20\d\d$/.test(t ?? "") && new RegExp(`(?<![\\d$€£¥,.])${t}(?!\\d| *(?:[$€£¥%]|bucks|dollars))`).test(typed); // "2k" and "$2,000" are no year
  const take = (from, to) => { for (let k = from; k <= to; k++) used.add(k); };
  const unit = (t = "") => UNITS[t.replace(/s$/, "")] ?? /^(hour|day|week|weekend|month|year)s?$/.exec(t)?.[1];
  const back = (n, u) => (u === "month" ? at(year, month - n, today.getDate()) : u === "year" ? at(year - n, month, today.getDate()) : dayOf(now, -n * (u === "day" ? 1 : 7)));
  const anchored = (i) => ANCHORS.has(toks[i - 1]) || (toks[i - 1] === "the" && ANCHORS.has(toks[i - 2]));
  const takeAnchor = (i) => { if (ANCHORS.has(toks[i - 1])) used.add(i - 1); else if (toks[i - 1] === "the" && ANCHORS.has(toks[i - 2])) take(i - 2, i - 1); };
  const found = (next) => { // "june to august" is one range
    if (range && first != null && next.start > range.start) range = { start: range.start, end: next.end }; else range = next;
    first = null; open = false;
  };
  const moved = (r, y) => { const by = y - new Date(r.start).getFullYear(), to = (t) => { const d = new Date(t); return +new Date(d.getFullYear() + by, d.getMonth(), d.getDate()); }; return { ...r, start: to(r.start), end: to(r.end) }; };
  /** A month, a season or a holiday. One without a year of its own is in the year that was said before, or comes to lie in one that is said later. */
  const foundIn = (next, y) => { found(y == null && inYear != null ? moved(next, inYear) : next); open = y == null && inYear == null; };
  const foundYear = (y, next = { start: at(y, 1), end: at(y + 1, 1) }) => { if (open) { range = moved(range, y); open = false; } else found(next); inYear = y; };
  const yearBehind = (i) => (unit(toks[i + 2]) === "year" && (/^(last|this)$/.test(toks[i + 1]) || (toks[i + 3] === "ago" && number(toks[i + 1]) > 0))) || (toks[i + 1] === "a" && unit(toks[i + 3]) === "year"); // "summer last year", "march 2 years ago", "a couple years ago"
  /** Which part of the time that begins at word i do the words before it name? k: where they begin. */
  const named = (i) => {
    const of = toks[i - 1] === "of" ? 1 : toks[i - 1] === "the" && toks[i - 2] === "of" ? 2 : 0, k = i - of - 1, third = THIRD[toks[k]], week = WEEK[toks[k - 1]];
    return third != null && (of || /^(early|mid|late)$/.test(toks[k])) ? { k, third } : of && unit(toks[k]) === "week" && week != null ? { k: k - 1, week } : null;
  };
  const partOf = (r, i) => {
    const part = named(i), long = (r.end - r.start) / 3;
    if (!part) return r;
    take(part.k, i - 1);
    if (part.week != null) return part.week < 0 ? { start: dayOf(r.end, -7), end: r.end } : { start: dayOf(r.start, 7 * part.week), end: dayOf(r.start, 7 * part.week + 7) };
    return { start: dayOf(r.start + part.third * long), end: part.third < 2 ? dayOf(r.start + (part.third + 1) * long, 1) : r.end };
  };
  /** "yesterday morning": these hours of the day, when word i names them. */
  const hoursOf = (day, i) => { const h = HOURS[toks[i]]; if (!h) return day; used.add(i); return { ...day, start: day.start + h[0] * HOUR, end: day.start + h[1] * HOUR }; };
  const beside = (i) => toks.some((w, k) => k !== i && !STOP.has(w) && (isName(w) || (w.endsWith("s") && isName(w.slice(0, -1))))); // is somebody named too?

  for (let i = 0; i < toks.length; i++) {
    const t = toks[i], prev = toks[i - 1] ?? "", next = toks[i + 1];
    if (t === "before" || t === "after" || t === "since") { if (i + 1 < toks.length) mode = t; used.add(i); continue; }
    if ((t === "to" || t === "until" || t === "and" || t === "through") && range && used.has(i - 1)) { first = i; continue; }
    const m = monthOf(t);
    if (m) {
      const after = yearBehind(i) ? 0 : dayNumber(next), before = !after ? dayNumber(prev === "of" ? toks[i - 2] : prev) : 0, d = after || before;
      let end = after ? i + 1 : i;
      const y = isYear(toks[end + 1]) ? Number(toks[++end]) : null;
      const asked = (t === "may" || t === "march") && i > 0 && i === toks.length - 1 && !STOP.has(prev) && !isName(t); // "dinner march", but not "you may"
      if (AMBIGUOUS.has(t) && !anchored(i) && y == null && !d && first == null && !asked && !named(i) && !yearBehind(i) && inYear == null) continue;
      const past = (m, d) => (at(year, m, d || 1) <= now ? year : year - 1);
      const yy = y ?? (prev === "last" && m === month ? year - 1 : past(m, d));
      const from = before ? i - (prev === "of" ? 2 : 1) : i;
      foundIn(d ? hoursOf({ start: at(yy, m, d), end: at(yy, m, d + 1) }, end + 1) : partOf(monthRange(yy, m), i), y ?? (prev === "last" ? yy : null));
      take(from, end); takeAnchor(from);
      if (toks[from - 1] === "on") used.add(from - 1);
      i = end;
      continue;
    }
    if (SEASONS[t]) {
      const [from, span] = SEASONS[t];
      const end = isYear(next) ? i + 1 : next === "of" && isYear(toks[i + 2]) ? i + 2 : i;
      // "hot spring", "summer internship" and "fall asleep" name no time. A season is one with a year or a word of time, with photos ("summer trip photos"), or as the last word ("cottage summer").
      const lead = i - (prev === "the" ? 2 : 1), led = /^(from|over|past|until)$/.test(toks[lead]), asked = i > 0 && i === toks.length - 1 && !STOP.has(prev) && !/^(hot|box|free|next|every|each)$/.test(prev);
      if (end === i && !anchored(i) && first == null && !asked && !led && !named(i) && !yearBehind(i) && inYear == null && !toks.some((w) => TYPE_WORDS[w]?.photo > 1)) continue;
      let sy;
      if (end > i) sy = from === 12 ? toks[end] - 1 : Number(toks[end]);
      else {
        sy = month >= from ? year : year - 1;
        if (prev === "last" && monthRange(sy, from, span).end > now) sy -= 1;
      }
      foundIn(partOf(monthRange(sy, from, span), i), end > i || prev === "last" ? sy : null);
      take(led ? lead : i, end); takeAnchor(i);
      i = end;
      continue;
    }
    const party = t === "new" && /^years?$/.test(next ?? "") ? "newyears" : t;
    if (HOLIDAYS[party]) {
      const [hm, hd] = HOLIDAYS[party], one = party === t ? i : i + 1, eve = toks[one + 1] === "eve", end = eve || toks[one + 1] === "day" ? one + 1 : one, own = isYear(toks[end + 1]);
      // Alone or with another word it is something to talk about: "christmas gift ideas". Beside a name or a kind it is a time: "photos from halloween", "tess new years eve". A text can say it too.
      const led = /^(from|over|on|at)$/.test(prev), time = toks.length > end - i + 1 && toks.every((w, k) => (k >= i && k <= end + own) || STOP.has(w) || ANCHORS.has(w) || HOURS[w] || unit(w) || number(w) || w === "ago" || isName(w) || isName(w.replace(/s$/, "")) || Object.values(TYPE_WORDS[w] ?? {}).some((worth) => worth > 1));
      if (anchored(i) || yearBehind(end) || led || time) {
        let y = own ? Number(toks[end + 1]) : at(year, hm, hd - eve) <= now ? year : year - 1;
        if (prev === "last" && y === year && now - at(year, hm, hd) < 7 * DAY) y -= 1;
        foundIn({ ...(eve ? hoursOf({ start: at(y, hm, hd - 1), end: at(y, hm, hd) + 5 * HOUR }, end + 1) : { start: at(y, hm, hd - 3), end: at(y, hm, hd + 4) }), named: !anchored(i) }, own || prev === "last" ? y : null);
        take(i, end + own); takeAnchor(i);
        i = end + own;
        continue;
      }
    }
    if (isYear(t) && (anchored(i) || mode || toks.length <= 3)) { foundYear(+t); used.add(i); takeAnchor(i); continue; }
    if (t === "earlier" && /^(today|this)$/.test(next)) { used.add(i); continue; }
    if (t === "recently" || t === "lately") { found({ start: dayOf(now, -30), end: tomorrow, named: true }); used.add(i); continue; }
    if (t === "day" && prev === "other") { found({ start: dayOf(now, -14), end: dayOf(now) }); take(i - 1, i); continue; } // "the other day"
    if (/^\d{1,2}(st|nd|rd|th)$/.test(t) && dayNumber(t) && /^(the|on)$/.test(prev) && next !== "of" && !monthOf(next) && (!next || (STOP.has(next) && next !== "one") || isName(next))) { // "on the 14th": the last one. A text can say it too
      const m = month - (dayNumber(t) > today.getDate());
      found({ start: at(year, m, dayNumber(t)), end: at(year, m, dayNumber(t) + 1), named: true }); used.add(i); continue;
    }
    if (/^(yesterdays?|yday|yest)$/.test(t)) { found(hoursOf({ start: dayOf(now, -1), end: dayOf(now) }, i + 1)); used.add(i); continue; }
    if (t === "today") { found({ start: dayOf(now), end: tomorrow }); used.add(i); continue; }
    if (t === "night" && prev === "last") { found({ start: dayOf(now, -1) + 17 * 3600000, end: Math.min(now + 1, dayOf(now) + 5 * 3600000) }); take(i - 1, i); continue; }
    if (HOURS[t] && prev === "this") { found({ start: dayOf(now) + (t === "morning" ? 0 : HOURS[t][0] * HOUR), end: dayOf(now) + HOURS[t][1] * HOUR }); take(i - 1, i); continue; }
    const of = next === "of" ? 1 : 0; // "the last couple of weeks"
    if ((prev === "last" || prev === "past") && number(t) && unit(toks[i + 1 + of])) { found({ start: back(number(t), unit(toks[i + 1 + of])), end: tomorrow }); take(i - 1, i + 1 + of); i += 1 + of; continue; }
    const u = unit(t);
    const saturday = dayOf(now, -((today.getDay() + 1) % 7)), weekend = (n) => { const sunday = dayOf(now, -(today.getDay() || 7) - 7 * n); return { start: dayOf(sunday, -2) + 17 * HOUR, end: dayOf(sunday, 1) }; }; // n: how many before the last one
    if (u && next === "before" && toks[i + 2] === "last") { // "the week before last"
      const sunday = dayOf(now, -today.getDay());
      found(u === "weekend" ? weekend(1) : u === "week" ? { start: dayOf(sunday, -14), end: dayOf(sunday, -7) } : u === "month" ? monthRange(year, month - 2) : { start: at(year - 2, 1), end: at(year - 1, 1) });
      take(i, i + 2); i += 2;
      continue;
    }
    if (u === "weekend" && prev === "the" && /^(over|on|during|from)$/.test(toks[i - 2])) { found(today.getDay() % 6 ? weekend(0) : { start: saturday, end: tomorrow }); used.add(i); continue; } // "over the weekend"
    if (u === "hour" && ["last", "past"].includes(prev)) { found({ start: now - 1.5 * HOUR, end: now + 1 }); take(i - 1, i); continue; }
    if (u && ["last", "this", "past"].includes(prev)) {
      const start = u === "month" ? at(year, month) : u === "year" ? at(year, 1) : dayOf(now, -today.getDay()); // a week starts on Sunday, as in the calendar
      const time = i > 1 && prev === "last" && u === "year" && toks[i - 2] === "time" && toks[i - 3] === "this"; // "this time last year"
      if (time) { found({ start: dayOf(back(1, u), -14), end: dayOf(back(1, u), 15) }); used.add(i - 2); used.add(i - 3); }
      else if (prev === "this" && u === "year") foundYear(year, named(i - 1) ? partOf({ start, end: at(year + 1, 1) }, i - 1) : { start, end: tomorrow });
      else if (prev === "this" && u === "month" && named(i - 1)) found(partOf({ start, end: at(year, month + 1) }, i - 1));
      else if (prev === "this") found({ start: u === "weekend" ? saturday : start, end: tomorrow });
      else if (u === "weekend") found(weekend(0));
      else if (prev === "past") found({ start: back(1, u), end: tomorrow });
      else if (u === "month") found(partOf({ start: at(year, month - 1), end: start }, i - 1));
      else if (u === "year") foundYear(year - 1, partOf({ start: at(year - 1, 1), end: start }, i - 1));
      else found({ start: dayOf(start, -7), end: start });
      take(i - 1, i);
      continue;
    }
    if (u === "month" && prev === "the" && named(i)) { // "the end of the month": the last one that has begun
      const some = partOf(monthRange(year, month), i);
      found({ ...(some.start <= now ? some : partOf(monthRange(year, month - 1), i)), named: true }); used.add(i); continue;
    }
    // "omar friday" and "friday night": the last one that was. A text can also just say that day.
    const full = WEEKDAYS.indexOf(t), wd = full >= 0 ? full : DAYS[t] ?? -1, sure = /^(last|on|since)$/.test(prev);
    if (wd >= 0 && !isName(t) && (sure || HOURS[next] || (!/^(sat|sun)$/.test(t) && beside(i)))) {
      const day = dayOf(now, -((today.getDay() - wd + 7) % 7 || 7));
      found({ ...hoursOf({ start: day, end: dayOf(day, 1) }, i + 1), named: !sure });
      take(sure ? i - 1 : i, i);
      continue;
    }
    const many = toks[i - 2] === "of" ? i - 3 : i - 2; // "a couple of weeks ago"
    if (t === "ago" && i >= 2 && number(toks[many]) && unit(prev)) {
      const n = number(toks[many]), u = unit(prev), vague = { couple: 1, few: 2 }[toks[many]] ?? 0, from = vague && toks[many - 1] === "a" ? many - 1 : many;
      if (u === "hour") found({ start: now - (1.5 * n + 0.5) * HOUR, end: now - 0.5 * n * HOUR });
      else if (u === "year" && open) foundYear(year - n);
      else {
        const long = u === "month" ? 30 * DAY : u === "year" ? 365 * DAY : u === "day" ? DAY : 7 * DAY;
        const center = back(n, u), slack = u === "day" ? vague * DAY : long * (u === "year" ? n / 4 : Math.max(0.5, 0.35 * n)); // "2 weeks ago" is not four, and not today
        found({ start: dayOf(center - slack), end: Math.min(tomorrow, dayOf(center + slack, 1)) });
      }
      if (u === "year") inYear = year - n;
      take(from, i);
      if (/^(like|about|maybe|around)$/.test(toks[from - 1])) used.add(from - 1); // "like 2 years ago"
    }
  }
  if (!range) return null;
  if (mode === "before") return { start: -Infinity, end: range.start };
  if (mode === "after") return { start: range.end, end: tomorrow };
  if (mode === "since") return { start: range.start, end: tomorrow };
  return range;
}
