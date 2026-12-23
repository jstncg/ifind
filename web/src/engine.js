import { fold, tokens, digits, stem, aux, headOf, numbersIn, detectKinds, KIND, CANON, GROUP_OF, KIND_WORDS, FORMS, NEAR, STOP, spellings, isQuestion, asksAny, asksAbout, talks } from "./lexicon.js";
import { nameParts, parseQuery } from "./query.js";

const PHONE = /(?:\+?1[ .-]?)?\(?\b\d{3}\)?[ .-]?\d{3}[ .-]?\d{4}\b/g;
/** A word with hyphens or points in it is also known without them: "email" finds e-mail, "xray" x-ray, and "usa" U.S.A. SIGNED: is it worth a look? */
const SIGNED = /\p{L}[-.]\p{L}/u, WHOLE = /(?<![\p{L}\p{N}@/.:-])(?:\p{L}(?:\.\p{L})+|\p{L}+(?:-\p{L}+){1,2})(?![\p{L}\p{N}@/-])/gu;
const UUID = /[0-9a-f]{8}-[0-9a-f]{4}/i;

const TYPE = { link: KIND.link, photo: KIND.photo, file: KIND.file };
export const isPhoto = (f) => /^(image|video)\//.test(f.mime);
/** Words for what a thing is, which its name seldom says. */
const SAYS = [[/pdf$/, "pdf document"], [/word|rtf|opendocument\.text|pages/, "word document"], [/sheet|excel|csv|numbers/, "spreadsheet excel document"], [/presentation|powerpoint|keynote/, "slides powerpoint presentation deck document"],
  [/^image/, "photo"], [/^video/, "video"], [/^audio/, "voice memo audio recording"], [/vcard/, "contact card phone number"], [/calendar/, "calendar invite event"]];
const SITES = [[/youtu|vimeo|tiktok|twitch/, "video"], [/maps\.|goo\.gl\/maps/, "map place directions location"], [/spotify|music\.apple|soundcloud/, "music song"], [/airbnb|booking\.com|hotel|vrbo/, "hotel stay"],
  [/aircanada|westjet|united\.com|delta\.com|expedia|kayak|skyscanner|flights/, "flight ticket"], [/docs\.google|notion\.|dropbox|drive\.google/, "document"], [/recipe/, "recipe"], [/instagram|tiktok/, "reel"], [/twitter|\/\/(www\.|mobile\.)?x\.com/, "tweet twitter"], [/youtu\.be/, "youtube"], [/zoom\.us|meet\.google/, "meeting call"], [/amazon|ebay|kijiji|etsy|ikea/, "shop buy"]];
const saysFor = (list, what) => list.filter(([rx]) => rx.test(what)).flatMap(([, w]) => w.split(" "));
/** What a link is, by its address. */
export const saysSite = (url) => saysFor(SITES, url);
const types = new Map();
export const saysType = (mime) => types.get(mime) ?? types.set(mime, saysFor(SAYS, mime)).get(mime); // thousands of files are of the same few types

/** What counts how much in the ranking: it orders what is only close to a search, and Ask reads its best texts. */
export const W = {
  meaning: 14, // the text nearest in meaning: more than one with all the words
  full: 0.6,   // a text with all the words is near too, also when its meaning was not read yet
  crowd: 200,  // near in meaning is what stands out from this many,
  floor: 0.3,  // and by at least this much
  least: 0.2,  // below this likeness the nearest text is not near at all ("croissant88")
  shows: 0.25, // a text without a typed word stands on the first screen from this likeness on,
  beside: 0.7, // and only when it is at least this near, measured by the nearest one that tells something: "bringing the blanket" is not related to a hot spring
  tells: 0.4,  // near enough in itself, also for a text that lacks a typed word. Below this likeness the nearest one is wrong twice as often as right
  sure: 0.5,   // and from here on when it says only the more common one of the typed words: "verification code" is no answer to "postal code". From the person or the time that was typed, `shows` is enough
  asksToo: 0.9, // for one that only asks: "what's the password again" is no answer to "gate code"
  half: 0.5,   // a text that says less than this much of the search,
  weak: 0.4,   // and is no nearer in meaning than this, stands behind "Show More" too
  stranger: 6, // less for a text that has nothing to do with the typed person. With 1 too many texts of strangers stand on the first screen.
  power: 3,    // half of the words are worth much less than half
  close: 0.4,  // a word that means nearly the same, from the list in lexicon.js
  vec: 0.3,    // a related word, from Apple's list
  split: 0.5,  // half of a compound: "break" for "breakup"
  typo: 0.8,   // "blisters" for "blitsers", when a few texts say "blitsers" too: after those
  begun: 0.7,  // "catch" for "cat", when there are texts with "cat"
  near: 0.6,   // a word in the text before or after
  title: 0.5,  // a word of the group's name: "trip" is first who says it, then the chat "Ski Trip"
  kind: 1.6,   // an address, a price, a time, when the question asks for one
  says: 1,     // a longer text says more than a short one
  asks: 0.9,   // less for a text that is a question itself: one looks for the answer
};
/** A word that stands for another one comes with its plural only. */
const forms = (w) => [w + "s", w + "es"];
const FEW = 10; // a word in no more texts than this may be a typo, also when somebody else made the same one: then the texts with the right word stand below, as related ones
/** Which letters a word has, as bits. One typo changes at most two of them, so most words need no closer look. */
const letters = (w) => { let bits = 0; for (let i = 0; i < w.length; i++) bits |= 1 << (w.charCodeAt(i) & 31); return bits; };
/** How many bits of a number are set. */
const count = (n) => { n -= (n >>> 1) & 0x55555555; n = (n & 0x33333333) + ((n >>> 2) & 0x33333333); return (((n + (n >>> 4)) & 0x0f0f0f0f) * 0x01010101) >>> 24; };
const KEYS = ["qwertyuiop", "asdfghjkl", "zxcvbnm"], place = (c) => { const r = KEYS.findIndex((k) => k.includes(c)); return [r, r < 0 ? -9 : KEYS[r].indexOf(c) + r / 2]; };
/** Does a finger easily take one of these letters for the other? They lie side by side, or both are vowels. */
const beside = (a, b) => { const [r, x] = place(a), [s, y] = place(b); return a === b || (Math.abs(r - s) < 2 && Math.abs(x - y) <= 1) || (/[aeiou]/.test(a) && /[aeiou]/.test(b)); };
/** Did the first two letters change places, as in "amrathon"? From five letters on: "abby" is not baby, and "elon" not Leon. */
const swapped = (a, b) => a.length > 4 && a[0] === b[1] && a[1] === b[0] && a.slice(2) === b.slice(2);
/** Is `typed` a slip for `word`, or another word? "lyft" is not left, "uber" is not user, and "gege" is not gee: Apple's list knows no names and no brands. The first letter is right, or only swapped with the second one, and one letter is
 *  swapped, doubled, missing, or the key beside it (or another vowel). Two slips count too: only long words get here with two. */
function slip(typed, word) {
  if (typed[0] !== word[0]) return swapped(typed, word);
  // Two slips: each letter that differs is a slip too, or the end is right. "breakup" is not break or breaking, and "startup" not started or standup.
  if (damerau(typed, word, 1) > 1) return typed.length === word.length ? [...typed].every((c, k) => beside(c, word[k]) || c === word[k - 1] || c === word[k + 1]) : typed.at(-1) === word.at(-1);
  let i = 1; while (i < typed.length && typed[i] === word[i]) i++;
  if (typed.length === word.length) return typed.slice(i + 1) !== word.slice(i + 1) || beside(typed[i], word[i]);
  if (typed.length > word.length) return beside(typed[i], typed[i - 1]) || (i + 1 < typed.length && beside(typed[i], typed[i + 1]));
  return word.length > 5 || word[i] === word[i - 1];
}
/** The number that would stand at place `at` if they were sorted. To sort them all takes ten times as long. */
export function nth(numbers, at) {
  const a = Float64Array.from(numbers);
  for (let lo = 0, hi = a.length - 1; lo < hi;) {
    const mid = a[(lo + hi) >> 1];
    let i = lo, j = hi;
    while (i <= j) { while (a[i] < mid) i++; while (a[j] > mid) j--; if (i <= j) { const x = a[i]; a[i++] = a[j]; a[j--] = x; } }
    if (at <= j) hi = j; else if (at >= i) lo = i; else break;
  }
  return a[at];
}
/** The same as list.sort((a, b) => of(b) - of(a)), also for equal ones, and three times as fast for very many: numbers alone are sorted without a call for each two of them. */
export function falling(list, of) {
  const n = list.length;
  if (n < 1000) return list.sort((a, b) => of(b) - of(a));
  const keys = Float64Array.from(list, of), sorted = keys.slice().sort(), out = new Array(n).fill(null), taken = new Uint32Array(n);
  for (let i = 0; i < n; i++) { // its place: behind all that have more, and behind those with as much that stood before it
    const k = keys[i];
    let lo = 0, hi = n;
    while (lo < hi) { const mid = (lo + hi) >> 1; if (sorted[mid] <= k) lo = mid + 1; else hi = mid; }
    out[n - lo + taken[n - lo]++] = list[i];
  }
  return out;
}
/** Most texts have no file and nothing beside their words: they share this list. */
const NONE = Object.freeze([]);
/** A text has the word of this posting, or has it once more. */
const more = (list, id, much) => { if (list[list.length - 2] === id) list[list.length - 1] += much; else list.push(id, much); };
/** The ids of the texts whose photo, link or file has the word of this posting. */
export const insideOf = (list) => new Set(list?.inside?.filter((_, i) => i % 2 === 0));
const K1 = 1.2, B = 0.75; // the usual numbers of BM25: how little the same word says when it stands there once more, and how much a word loses in a long text
const DAY = 86400000;

export class MessageIndex {
  constructor() {
    this.docs = [];
    this.lengths = []; // of each text, and its time: side by side, because a search asks for those of very many
    this.times = [];
    this.byGuid = new Map();
    this.postings = new Map();
    this.vocab = null;
    this.lists = null; // the chats, see below
    this.totalLength = 0;
    this.peopleCache = null;
    this.related = new Map();
    this.meaning = new Map(); // question -> Map(guid -> how near in meaning), from mac/Meaning.swift
    this.early = new Map(); // what was read about texts that are not here yet
    this.whole = true; // are all texts in? While the older ones are still being read, a word that none has is no slip: one of those may have it
    this.aliases = {}; // contact name -> [nickname, phone, email, ...]
    this.members = {}; // the id of a group -> the names of the people in it
  }

  parse(raw, now = Date.now(), times = true) {
    const people = this.people(), glued = [];
    // "wifipassword": nobody wrote that, and no name begins with it, but texts say "wifi password".
    if (!/["\u201C\u201D]/.test(raw)) raw = String(raw).replace(/(?<![\p{L}\p{N}@./:_-])\p{L}{5,}(?![\p{L}\p{N}@./:_-])/gu, (typed, at, all) => {
      const word = typed.toLowerCase(), last = at + typed.length === all.length;
      if (tokens(word)[0] !== word || !this.whole || !this.lacks(word) || people.some((n) => [n, ...(this.aliases[n] ?? [])].some((a) => nameParts(a).some((part) => part.startsWith(word))))) return typed;
      const two = this.split(word, last);
      if (two) glued.push(word);
      return two && !this.related.has(word) ? two.words.join(" ") : typed; // a word that Apple's list knows is one, also when nobody here wrote it: "campus" is no camp
    });
    const q = parseQuery(raw, { people, aliases: this.aliases, groups: this.groups, now, times,
      isWord: (t) => this.postings.has(t), common: (t, name) => this.common(t, name), startsWord: (t) => this.withPrefix(t, 1).length > 0, near: (a, b) => this.whole && damerau(a, b, 1) <= 1 });
    return Object.assign(q, { glued });
  }

  /** The two words that stand as one here, when texts have them one after the other: "haircut" -> hair, cut. ids: these texts. open: the second one may be unfinished. */
  split(word, open = false) {
    const key = `${word}${open ? "*" : ""}`;
    this.sortedVocab();
    if (this.halves.has(key)) return this.halves.get(key);
    let best = null;
    for (let i = 1; i < word.length; i++) {
      const a = word.slice(0, i), b = word.slice(i), one = this.postings.get(a), two = this.postings.get(b), ids = new Set();
      if (!one || (!two && !open) || /^[ai]$/.test(a) || (b.length < 2 && !(open && i > 3)) || (STOP.has(a) && STOP.has(b))) continue; // "away" is not "a way"
      const list = !open && two.length < one.length ? two : one, fits = open ? (w) => w?.startsWith(b) : (w) => w === b;
      for (let k = list.length - 2; k >= 0 && k >= list.length - 6000; k -= 2) if (this.docs[list[k]].words.some((w, n, all) => w === a && fits(all[n + 1]))) ids.add(list[k]); // of the newest 3,000 texts
      if (ids.size > (best?.ids.size ?? 0)) best = { words: [a, b], ids };
    }
    this.halves.set(key, best);
    return best;
  }

  /** What was typed as two words and stands as one in the texts: "haircut" -> [hair, cut]. The last one typed may be unfinished. */
  joint(typed) {
    const out = new Map();
    typed.forEach((b, i) => {
      const a = typed[i - 1];
      if (!i || a.length + b.length < 5 || /^[ai]$/.test(a) || (STOP.has(a) && STOP.has(b))) return;
      for (const w of i === typed.length - 1 ? this.withPrefix(a + b, 20) : this.postings.has(a + b) ? [a + b] : []) out.set(w, [a, w.slice(a.length)]);
    });
    return out;
  }

  /** Related words per query term, e.g. from on-device word embeddings: term -> [[word, distance], ...]. */
  setRelated(term, list) { this.related.set(term, list); }

  setMeaning(question, near) { if (this.meaning.size > 300) this.meaning.clear(); this.meaning.set(question.trim(), new Map(near)); }

  /** The texts with a word: id, how much, id, how much. The list also has the one string for its word, else each text would keep a copy of all its words, and the head of its group ("addy": address).
   *  And `inside`: the texts whose photo, link or file has the word, and how much it says about that thing. */
  posting(word) {
    let list = this.postings.get(word);
    if (!list) { list = []; list.word = word; list.head = headOf(word); list.inside = null; this.postings.set(word, list); }
    return list;
  }

  /** All texts, the oldest first. The index has them in the order of the database, and that is not the order of time: on a new Mac iCloud brings old texts after the new ones. */
  get byDate() {
    const list = (this.dated ??= []); let late = false;
    for (let i = list.length; i < this.docs.length; i++) { late ||= i > 0 && list[i - 1].t > this.docs[i].t; list.push(this.docs[i]); }
    return late ? list.sort((a, b) => a.t - b.t || a.id - b.id) : list;
  }

  /** Every chat with its texts, the oldest first. The chat that began first comes first. Made when somebody asks for them: the start adds many parts, and nobody looks at the chats between two of them. */
  get chats() {
    if (this.lists) return this.lists;
    const lists = new Map(), order = (a, b) => a.t - b.t || a.id - b.id;
    for (const d of this.docs) { const list = lists.get(d.chatId); if (list) list.push(d); else lists.set(d.chatId, [d]); }
    for (const list of lists.values()) {
      if (list.some((d, i) => i && order(list[i - 1], d) > 0)) list.sort(order);
      for (let i = 0; i < list.length; i++) list[i].pos = i;
    }
    return (this.lists = new Map([...lists].sort(([, a], [, b]) => order(a[0], b[0]))));
  }

  add(messages) {
    let added = 0;
    for (const m of messages) {
      if (!m || !m.guid || this.byGuid.has(m.guid)) continue;
      const id = this.docs.length, text = String(m.text ?? ""), words = tokens(text), extra = [];
      for (let i = 0; i < words.length; i++) {
        const list = this.posting(words[i]);
        words[i] = list.word;
        if (list.head && !extra.includes(list.head)) extra.push(list.head);
        more(list, id, 1);
      }
      for (const w of numbersIn(text)) if (!extra.includes(w)) extra.push(w);
      if ((text.includes("-") || text.includes(".")) && SIGNED.test(text)) for (const [m] of text.matchAll(WHOLE)) { const w = fold(m.toLowerCase()).replace(/[-.]/g, ""); if (!extra.includes(w) && !words.includes(w)) extra.push(w); }
      let kinds = detectKinds(text, m.attachments ?? 0);
      for (const f of m.files ?? []) kinds |= isPhoto(f) ? KIND.photo : KIND.file;
      if ((m.attachments ?? 0) && !m.files) kinds |= KIND.photo | KIND.file; // an export does not say which
      if (kinds & KIND.phone) for (const n of text.match(PHONE) ?? []) extra.push(digits(n));
      // Without ".mov": that is also what is left of "move" and "moving", and then every video is about moving.
      for (const f of m.files ?? []) { if (!UUID.test(f.name)) extra.push(...tokens(f.name.replace(/\.mov$/i, ""))); extra.push(...saysType(f.mime ?? "")); }
      if (kinds & KIND.link) extra.push("link", ...saysFor(SITES, text));
      const doc = {
        id, guid: m.guid, chatId: m.chatId ?? m.chat ?? "", chat: m.chat ?? m.sender ?? "",
        sender: m.sender ?? "", from: m.from, me: !!m.fromMe, green: !!m.green, t: m.t, text,
        kinds, words, extra: extra.length ? extra : NONE, length: words.length + extra.length, pos: 0, // pos, its place in the chat, comes below. Added there it would cost each text 90 bytes
        question: isQuestion(text), asks: -1, handle: m.handle, files: m.files?.length ? m.files : NONE, group: !!m.group, card: m.card, inside: null,
      };
      this.docs.push(doc);
      this.lengths.push(doc.length); this.times.push(doc.t);
      this.byGuid.set(doc.guid, doc);
      this.totalLength += doc.length;
      for (const w of extra) more(this.posting(w), id, 0.5);
      added++;
    }
    if (added) {
      this.vocab = null;
      this.peopleCache = null;
      if (this.early.size) for (const m of messages) { const rows = this.early.get(m?.guid); if (rows && this.byGuid.has(m.guid)) { this.early.delete(m.guid); this.enrich(rows); } }
      // A text that comes in while iFind runs is almost always newer than everything in its chat: append it. Else the chats are made again.
      if (!this.lists?.size) this.lists = null;
      else for (const d of this.docs.slice(-added)) {
        const list = this.lists.get(d.chatId);
        if (list && !(list[list.length - 1].t <= d.t)) { this.lists = null; break; }
        if (list) d.pos = list.push(d) - 1; else this.lists.set(d.chatId, [d]);
      }
    }
    return added;
  }

  /** What was read inside links, files and photos: [kind, key, guid, title, site, body, labels]. */
  enrich(rows) {
    let changed = 0;
    for (const row of rows) {
      const [kind, key, guid, title, site, body, labels] = row, d = this.byGuid.get(guid);
      if (!d) { this.early.set(guid, [...(this.early.get(guid) ?? []), row]); continue; }
      const again = d.inside; // of another thing in the same text
      (d.inside ??= {})[key] = { kind, title, site, body, labels };
      const seen = new Set();
      for (const [text, worth, much] of [[title, 1, 1.5], [labels, 0.9, 1.5], [kind === "link" ? site : "", 0.9, 1], [body, 0.85, 0.4]]) if (text) for (const word of tokens(text)) {
        const list = this.posting(word);
        if (!seen.has(list)) { seen.add(list); list.push(d.id, 0); (list.inside ??= []).push(d.id, worth); } // the fields stand in the order of their worth
        list[list.length - 1] = Math.min(2.5, list[list.length - 1] + much);
      }
      if (title) for (const w of aux(title)) {
        const list = this.posting(w);
        if (!seen.has(list) && !(again && insideOf(list).has(d.id))) { list.push(d.id, 0.5); (list.inside ??= []).push(d.id, 0.9); }
      }
      changed++;
    }
    if (changed) this.vocab = null;
    return changed;
  }

  get size() { return this.docs.length; }

  people() {
    if (this.peopleCache) return this.peopleCache;
    const counts = new Map();
    this.groups = new Set();
    this.theirs = new Map(); // name -> the texts that they wrote, and all of the chat with them
    const add = (name, id) => { const list = this.theirs.get(name); if (!list) this.theirs.set(name, [id]); else if (list[list.length - 1] !== id) list.push(id); };
    for (const d of this.docs) {
      add(d.sender, d.id); add(d.chat, d.id);
      if (d.group) this.groups.add(d.chat);
      if (!d.me && d.sender) counts.set(d.sender, (counts.get(d.sender) ?? 0) + 1);
      if (d.chat) counts.set(d.chat, (counts.get(d.chat) ?? 0) + 1);
    }
    this.peopleCache = [...counts.entries()].sort((a, b) => b[1] - a[1]).map(([n]) => n);
    return this.peopleCache;
  }

  sortedVocab() {
    if (!this.vocab) { this.vocab = [...this.postings.keys()].sort(); this.bits = null; this.fixes = new Map(); this.halves = new Map(); this.insides = new Map(); }
    return this.vocab;
  }

  withPrefix(prefix, cap = 60) {
    const v = this.sortedVocab();
    let lo = 0, hi = v.length;
    while (lo < hi) { const mid = (lo + hi) >> 1; if (v[mid] < prefix) lo = mid + 1; else hi = mid; }
    const out = [];
    for (let i = lo; i < v.length && v[i].startsWith(prefix) && out.length < cap; i++) out.push(v[i]);
    return out;
  }

  /** The words of the texts that have this one inside, from four letters on: "uneasy" for easy. */
  inside(word) {
    const vocab = this.sortedVocab();
    if (word.length > 3 && !this.insides.has(word)) this.insides.set(word, vocab.filter((w) => w.includes(word) && !w.startsWith(word)));
    return this.insides.get(word) ?? [];
  }

  /** Has no text this word, nor a longer one with it? */
  lacks(word) { return !this.withPrefix(word, 1).length && !this.inside(word).length; }

  /** The nearest words in the texts. Letters can be wrong, a number is what it is: "tullip99" is tulip99, but 777125 is not 777124. */
  corrections(word) {
    const max = word.length >= 7 ? 2 : 1, vocab = this.sortedVocab(), mine = letters(word), number = word.replace(/\D/g, ""), out = [];
    if (word.length < 4 || number === word || this.related.has(word) || !this.whole) return out; // a word Apple's list knows is no typo, also when nobody here wrote it: "breakup" is not "breaking"
    if (this.fixes.has(word)) return this.fixes.get(word);
    if (!this.bits) { this.bits = new Int32Array(vocab.length); for (let i = 0; i < vocab.length; i++) this.bits[i] = letters(vocab[i]); }
    for (let i = 0; i < vocab.length; i++) {
      if (count(this.bits[i] ^ mine) > 2 * max) continue;
      const v = vocab[i];
      if (Math.abs(v.length - word.length) > max || v === word) continue;
      const limit = v[0] === word[0] ? max : word.length >= 5 ? 1 : 0;
      const dist = limit ? damerau(word, v, limit) : 1;
      if (dist <= limit && v.replace(/\D/g, "") === number) out.push([v, dist, this.postings.get(v).length]);
    }
    const best = out.sort((a, b) => a[1] - b[1] || b[2] - a[2]).slice(0, 5).map((x) => x[0]);
    this.fixes.set(word, best);
    return best;
  }

  /** The other forms of a word in the texts: went and going for go, dentists for dentist. */
  forms(word) {
    const root = stem(word), same = (w) => w !== word && this.postings.has(w);
    return word.length < 2 ? [] : [...new Set([...(FORMS.get(word) ?? FORMS.get(root) ?? []), ...(word.length > 3 ? this.withPrefix(root).filter((w) => stem(w) === root) : [])])].filter(same);
  }

  /** What was meant by a word that no text has: the nearest one that has been written. A word that stands in one text only is that word, however common another one is that is a letter away. */
  meant(word) { return !this.lacks(word) ? word : this.corrections(word).find((w) => slip(word, w)) ?? word; }

  /** The words of the texts that stand for a typed one. words: word -> how much it counts. related: the ones that are only close to it -> how much of it they are (see W). same: the typed word, its stem and its other
   *  spellings. slips: what only stands in for a typing error. typing: the word may be unfinished, so it also stands for every word that begins with it, however short it is. */
  expand(term, typing = false, exact = false) {
    const has = (w) => this.postings.has(w), root = stem(term), same = new Set([term, root]), head = CANON.get(term) ?? CANON.get(root);
    if (head) for (const w of GROUP_OF.get(head)) same.add(w);
    const texts = [...new Set([root, ...this.withPrefix(term)])].reduce((n, w) => n + (this.postings.get(w)?.length ?? 0) / 2, 0); // that say it, or a longer word that it begins
    const typos = texts <= FEW ? this.corrections(term).filter((w) => slip(term, w)) : []; // only what a hand types by mistake: for "breakup", a text with "break" would stand above all that are near in meaning
    const slips = new Set(typos.flatMap((w) => [w, ...forms(w)])), pieces = new Set(); // "flowerpot" may be written flower pot, but "break" alone is not a breakup
    if (!texts) {
      const parts = term.match(/^([a-z]+)(\d+)$/) || term.match(/^(\d+)([a-z]+)$/);
      if (parts && !typos.length) { pieces.add(parts[1]); pieces.add(parts[2]); }
      for (let i = 3; i <= term.length - 3; i++) if (has(term.slice(0, i)) && has(term.slice(i))) { pieces.add(term.slice(0, i)); pieces.add(term.slice(i)); break; }
      // "tracer" is inside "raytracer"; if it is inside nothing, it is probably a typo.
      if (same.size <= 2) for (const w of this.inside(term).slice(0, 20 - same.size)) same.add(w);
      if (same.size <= 2) for (const w of typos) same.add(w);
    }
    const words = new Map(), related = new Map(), put = (w, much, part) => { if (!has(w) || words.has(w)) return; words.set(w, much); if (part) related.set(w, part); };
    // "cat" is also the start of "catch". When texts say "cat" itself, those come first. A small word ("an", "he") is more often the start of another.
    const whole = term.length > 2 && !STOP.has(term) && has(term);
    const starts = (w) => { words.set(w, 0.8); if (whole && w !== term && stem(w) !== root && !forms(term).includes(w)) related.set(w, W.begun); };
    if (typing) for (const w of this.withPrefix(term, Infinity)) starts(w);
    for (const w of same) {
      if (has(w)) { words.set(w, 1); related.delete(w); }
      // What is left of "fired" is "fir", and "first" starts with that too: of a short stem only its own forms count. A long one has its family: married, marriage.
      if (w === root && root !== term) { for (const p of this.withPrefix(root, Infinity)) if (root.length > 4 || stem(p) === root || p === `${root}e`) put(p, 0.8); }
      else if (w === term) { if (w.length >= 3) for (const p of this.withPrefix(w)) if (!words.has(p)) starts(p); }
      else for (const p of forms(w)) put(p, 0.8); // "pass" for "password" is also passes, but not passable or passenger
    }
    if (term.length >= 4) for (const w of [term.replace(/(?<!^new|s)s$/, ""), term.replace(/e$/, "ing")]) put(w, 0.8); // movies: movie, fire: firing. But news is not new
    for (const w of FORMS.get(term) ?? FORMS.get(root) ?? []) if (has(w)) { words.set(w, 0.8); related.delete(w); } // went: go
    for (const w of pieces) put(w, 0.6, W.split);
    for (const w of typos) put(w, 0.8, W.typo);
    if (!exact) {
      const meant = texts ? term : this.meant(term); // "operatuon" is operation, so "surgery" is near it too
      for (const near of new Set([...(NEAR.get(meant) ?? []), ...(NEAR.get(stem(meant)) ?? [])])) for (const w of [near, near + "s"]) put(w, 0.6, W.close);
      for (const [w, distance] of this.related.get(term) ?? []) put(w, Math.max(0.2, 0.9 - distance), W.vec);
    }
    return { term, same, words, related, slips };
  }

  /** How often words with this beginning stand in the texts. */
  places(start) { let n = 0; for (const w of this.withPrefix(start, Infinity)) n += this.postings.get(w).length / 2; return start ? n : 0; }

  /** Is it an ordinary word in the texts, or mostly how friends call this person? Apple's list knows few names. */
  common(word, name) { const n = (this.postings.get(word)?.length ?? 0) / 2; return n > 0 && (this.related.has(word) || n > Math.max(5, (this.theirs?.get(name)?.length ?? 0) / 5)); }

  /** Is this a word at all? "asdf" is near something in meaning too. */
  knows(term) { return this.postings.has(term) || this.postings.has(stem(term)) || this.related.has(term) || this.withPrefix(term, 1).length > 0; }

  /** A text with so many before and after it in its chat. */
  context(guid, before, after) {
    const d = this.byGuid.get(guid);
    if (!d) return [];
    const list = this.chats.get(d.chatId);
    return list.slice(Math.max(0, d.pos - before), d.pos + after + 1);
  }

  /** The two texts before and the two after this one in its chat, when they are no more than half an hour away. */
  neighbors(d) { return this.chats.get(d.chatId).slice(Math.max(0, d.pos - 2), d.pos + 3).filter((o) => o !== d && Math.abs(o.t - d.t) <= 1800000); }

  /** Ranks the texts for a search. each: the best first, with its score. words: all that count for a hit. highlight: those that are lit. whole: see the end of rank. */
  search(input, { now = Date.now() } = {}) { return rank(this, typeof input === "string" ? this.parse(input, now) : input, now); }
}

/** Does the text have what stands in quotes? The apostrophe of a phone is another sign than the one of a keyboard. */
const quotes = (text, phrases) => { const low = text.toLowerCase().replaceAll("\u2019", "'"); return phrases.every((p) => low.includes(p.replaceAll("\u2019", "'"))); };

/** Is the text from this time? */
const during = (d, range) => d.t >= range.start && d.t < range.end;

/** The words that stand for each typed one, see expand. rare: how seldom they are. share: how much of the whole search this one is. */
function wordsOf(index, q) {
  const groups = q.terms.map((t) => index.expand(t, t === q.typing, q.exact)), texts = Math.max(1, index.docs.length);
  if (!q.exact) {
    // "hair cut" is also "haircut", and the other way round.
    for (const [word, two] of index.joint(tokens(q.raw))) {
      for (const g of groups) if (two.some((w, i) => w === g.term || (i && g.term === q.typing && w.startsWith(g.term)))) { g.words.set(word, 1); g.related.delete(word); }
    }
    for (const g of groups) if (index.postings.has(g.term)) g.apart = index.split(g.term);
  }
  for (const g of groups) {
    let n = 0;
    for (const w of g.term === q.typing ? g.words.keys() : g.same) n += (index.postings.get(w)?.length ?? 0) / 2;
    g.rare = Math.log(1 + texts / (1 + n));
  }
  // A rare word says more about what is meant than a common one: half of a word's share comes from that.
  const all = groups.reduce((sum, g) => sum + g.rare, 0) || 1;
  for (const g of groups) g.share = 0.5 / groups.length + (0.5 * g.rare) / all;
  return groups;
}

/** What the words are worth in each text that has one (BM25). Only numbers: a short beginning ("th") is in very many texts, and making something for each of them takes longer than all the rest.
 *  Each group gets two lists beside it. inside: how much of the word stands in the photo, link or file of a text. named: whether a title, or what a photo shows, has it as it was typed (fits). */
function pointsOf(index, q, groups) {
  const texts = Math.max(1, index.docs.length), average = index.totalLength / texts || 1, { lengths } = index, points = new Float64Array(texts), worded = []; // worded: the texts that have a word
  for (const g of groups) {
    const word = index.meant(g.term), close = new Map(); // close: text -> how many words that are only close stand in print there
    g.fits = (w) => (w === word ? 2 : g.term === q.typing && w.startsWith(word) ? 1 : 0); // 2: this is the word, 1: it is the beginning of this one
    for (const [w, weight] of g.words) {
      const list = index.postings.get(w), part = g.related.get(w) ?? 1;
      if (list.inside) {
        const most = (g.inside ??= new Float64Array(texts)), fit = g.fits(w), named = fit && (g.named ??= new Uint8Array(texts));
        for (let i = 0; i < list.inside.length; i += 2) {
          const id = list.inside[i], much = list.inside[i + 1], printed = much < 0.9; // in a photo, a page or a document
          // There one word that is only close in meaning says nothing: "VISA" on a receipt is no passport. Two do: "lease" and "tenancy" for "contract".
          if (printed && part <= W.close) { close.set(id, (close.get(id) ?? 0) + 1); if (close.get(id) < 2) continue; }
          most[id] = Math.max(most[id], much * part);
          if (fit && !printed) named[id] = Math.max(named[id], fit);
        }
      }
      const has = list.length / 2, idf = Math.log(1 + (texts - has + 0.5) / (has + 0.5));
      for (let i = 0; i < list.length; i += 2) {
        const id = list[i], f = list[i + 1];
        if (!points[id]) worded.push(id);
        points[id] += weight * idf * (f * (K1 + 1)) / (f + K1 * (1 - B + B * lengths[id] / average));
      }
    }
  }
  for (const g of groups) if (g.apart) {
    const much = Math.log(1 + texts / (1 + index.postings.get(g.term).length / 2));
    for (const id of g.apart.ids) { if (!points[id]) worded.push(id); points[id] += much; }
  }
  return { points, worded };
}

/** The texts that say all the words which the search reads as a person or a time. "mom's operation" may be a text by Dad. */
function sayingNames(index, said = []) {
  const says = new Set();
  said.forEach((w, i) => {
    const ids = new Set();
    for (const p of index.postings.has(w) ? [w, ...index.withPrefix(w)] : index.withPrefix(w)) {
      const list = index.postings.get(p);
      for (let j = 0; j < list.length; j += 2) if (!i || says.has(list[j])) ids.add(list[j]);
    }
    says.clear();
    for (const id of ids) says.add(id);
  });
  return says;
}

/** Texts by who wrote them, from when they are, or what is in them. The newest 400. */
function byPersonOrTime(index, q) {
  index.people(); // makes the lists of theirs
  const some = q.people.length ? Array.from(new Set(q.people.flatMap((p) => index.theirs.get(p) ?? [])), (id) => index.docs[id]) : index.docs;
  const fit = some.filter((d) => (!q.range || during(d, q.range)) && (!q.kinds || q.people.length || q.range || d.kinds & q.kinds) && (!q.filter || q.filter(d)));
  return falling(fit, (d) => d.t).slice(0, 400);
}

function rank(index, q, now) {
  const groups = wordsOf(index, q), { points, worded } = pointsOf(index, q, groups), { times } = index, keep = q.filter ?? null, typed = tokens(q.raw);
  const names = new Set(q.people), sure = new Set(q.sure), theirs = (d, whose = names) => whose.has(d.sender) || whose.has(d.chat);

  // Does a text only ask? One that has all the typed words is asked more closely: does it only ask about these?
  const known = new Set([...typed, ...groups.flatMap((g) => [...g.words.keys()].filter((w) => !g.related.has(w)))]), looked = new Map();
  const saysAll = (d) => groups.length > 0 && groups.every((g) => d.words.some((w) => g.words.has(w) && !g.related.has(w)));
  const only = (d) => {
    if (!looked.has(d.id)) looked.set(d.id, !saysAll(d) ? d.question : (d.asks < 0 ? (d.asks = +asksAny(d.text)) : d.asks) > 0 && asksAbout(d.text, (w) => known.has(w)));
    return looked.get(d.id);
  };

  // The texts that are here for another reason than their words, and how near they are in meaning.
  const also = new Map(), phrased = q.phrases.length ? index.docs.filter((d) => quotes(d.text, q.phrases)).map((d) => d.id) : [], says = sayingNames(index, q.said);
  for (const id of phrased) also.set(id, 0);
  if (q.people.length || q.range || q.kinds) for (const d of byPersonOrTime(index, q)) also.set(d.id, 0);
  for (const id of says) also.set(id, 0);
  const meaning = index.meaning.get(q.about), far = new Set(); // far: only a little near, see W.beside
  if (meaning?.size) {
    let near = [];
    for (const [guid, much] of meaning) { const d = index.byGuid.get(guid); if (d && (d.kinds || !talks(d.words)) && (!keep || keep(d))) near.push([d, much]); } // "1 sec" is near to everything
    // With a person or a time, the nearest of theirs, or of those that say it.
    const fits = near.filter(([d]) => says.has(d.id) || ((!sure.size || theirs(d, sure)) && (!q.range || during(d, q.range))));
    if (fits.length >= 5) near = fits;
    // What counts is how far a text stands out from the crowd of the nearest ones, not the number itself: that differs per question. When somebody asked the same before, the nearest text of all is
    // that question. So what tells something is measured from the nearest text that does not only ask with the typed words.
    const same = (d) => saysAll(d) && only(d), best = near[0]?.[1] ?? 0, tells = near.find(([d]) => !same(d))?.[1] ?? best, crowd = near[Math.min(near.length, W.crowd) - 1]?.[1] ?? 0;
    for (const [d, much] of near) {
      if (much < Math.max(W.shows, (only(d) ? W.asksToo : W.beside) * tells)) far.add(d.id);
      if (much > crowd && much > W.least) also.set(d.id, (much - crowd) / Math.max(W.floor, (same(d) ? best : tells) - crowd));
    }
  }

  // The candidates. The best by their words, newer ones first, are enough to rank: 5,000, and what is here for another reason.
  const enough = groups.length && (!q.people.length || q.typing) && !q.range && !q.phrases.length ? 5000 : Infinity, least = (all) => nth(all, all.length - enough);
  const worth = (id, n) => n + times[id] * 1e-16 + (names.size && theirs(index.docs[id]) ? 1e6 : 0) + (q.kinds && index.docs[id].kinds & q.kinds ? 1e3 : 0); // "maya home": all of hers that say it. "when i": first those with a time
  const cand = new Map(), add = (id) => { let c = cand.get(id); if (!c) cand.set(id, (c = { points: 0, lexical: false, near: 0 })); return c; };
  const texts = keep ? worded.filter((id) => keep(index.docs[id])) : worded, worths = texts.length > enough ? texts.map((id) => worth(id, points[id])) : null, from = worths && least(worths);
  texts.forEach((id, i) => { if (!worths || worths[i] >= from || also.has(id)) cand.set(id, { points: points[id], lexical: true, near: 0 }); });
  for (const [id, much] of also) if (!keep || keep(index.docs[id])) add(id).near = much;
  for (const id of phrased) if (cand.has(id)) cand.get(id).lexical = true;
  if (cand.size > enough) {
    const all = [...cand].map(([id, c]) => [id, worth(id, c.points + c.near)]), from = least(all.map(([, n]) => n));
    for (const [id, n] of all) if (n < from) cand.delete(id);
  }

  // The texts right beside the 300 best ones: what one of them lacks can stand in the next.
  const of = (id) => cand.get(id).points;
  let lexical = [...cand.keys()].filter((id) => cand.get(id).lexical);
  if (lexical.length > 300) { const least = nth(lexical.map(of), lexical.length - 300); lexical = lexical.filter((id) => of(id) >= least); }
  const beside = new Map(), pair = (a, b) => { const list = beside.get(a); if (list) list.add(b); else beside.set(a, new Set([b])); };
  for (const id of lexical.sort((a, b) => of(b) - of(a)).slice(0, 300)) for (const n of index.neighbors(index.docs[id])) {
    if (!keep || keep(n)) add(n.id);
    pair(n.id, id); pair(id, n.id);
  }
  let most = 1e-6;
  for (const c of cand.values()) if (c.points > most) most = c.points; // no Math.max(...list): 100,000 are too many for it

  /** How much of each typed word a text has: 1 for the word itself or another form of it. */
  const covered = new Map(), roots = groups.map((g) => stem(g.term)), titles = new Map();
  const titleOf = (d) => { if (!titles.has(d.chatId)) titles.set(d.chatId, new Set(tokens(d.chat))); return titles.get(d.chatId); }; // the words of a group's name count a little in every text of that group
  /** Is one of these words the typed one, or another form of it? A stem is always the beginning of its word, so most of them need no closer look. */
  const holds = (words, term, root) => { const first = root.charCodeAt(0); for (const w of words) if (w === term || (w.charCodeAt(0) === first && w.startsWith(root) && stem(w) === root)) return true; return false; };
  const cover = (d, g, root) => {
    if (holds(d.words, g.term, root) || holds(d.extra, g.term, root) || g.apart?.ids.has(d.id)) return 1;
    let best = Math.max(g.inside?.[d.id] ?? 0, d.group && titleOf(d).has(g.term) ? W.title : 0);
    for (const words of [d.words, d.extra]) for (const w of words) if (g.words.has(w)) {
      const much = g.related.get(w) ?? 1;
      best = Math.max(best, much === W.begun && d.files.some((f) => !UUID.test(f.name) && tokens(f.name).includes(w)) ? 1 : much); // bankstatement.pdf is a whole hit for "bank", but a contact card is none for "car"
      if (best === 1) return 1;
    }
    return best;
  };
  const coverage = (d) => { if (!covered.has(d.id)) covered.set(d.id, groups.map((g, i) => cover(d, g, roots[i]))); return covered.get(d.id); };

  const run = typed.length > 1 ? ` ${typed.join(" ")}` : null; // the search, word for word
  const wordForWord = (d) => { if (!d.words.includes(typed[0])) return 0; const all = ` ${d.words.join(" ")}`; return all === run ? 2 : all.includes(run) ? 1.5 : 0; };
  const people = q.people.map((p) => p.toLowerCase()), firstNames = new Set(people.map((p) => p.split(/\s+/)[0])), types = Object.entries(q.types ?? {}), asking = isQuestion(q.raw);

  const hits = [];
  for (const [id, c] of cand) {
    const d = index.docs[id], reasons = [], matched = [], said = says.has(id), inTime = !!q.range && during(d, q.range);
    let score = 0, complete = !groups.length, full = false, whole = 0, another = false, part = 0, bare = groups.length > 0; // whole: how many of the typed words it has. bare: not even another word for one of them
    if (groups.length) {
      // "raj flight": when Raj writes "ac 871 lands 640pm", that is his flight, also without the word.
      const own = q.kinds & d.kinds && theirs(d, sure) ? coverage(d).map((v, i) => (v < 0.8 && KIND_WORDS[q.terms[i]] & d.kinds ? 0.8 : v)) : coverage(d);
      whole = own.filter((v) => v >= 0.8).length; full = whole === own.length; bare = !own.some(Boolean);
      another = whole > 0 && own.some((v, i) => v < 0.8 && own.some((o, k) => o >= 0.8 && groups[i].rare > groups[k].rare)); // it says only the more common one
      const around = [...own]; // with what the texts beside it say
      for (const n of beside.get(id) ?? []) coverage(index.docs[n]).forEach((v, i) => { if (v > around[i]) around[i] = v; });
      let count = 0, related = false;
      q.terms.forEach((t, i) => {
        const has = own[i] < 0.8 && KIND_WORDS[t] & d.kinds ? 0.6 : own[i];
        if (!has) { part += W.near * around[i] * groups[i].share; return; }
        count += has; part += has * groups[i].share; matched.push(t);
        if (has === own[i] && has < 0.8) related = true;
      });
      if (related) reasons.push("related");
      complete = count >= groups.length * 0.8;
      if (q.typing && d.words.includes(q.typing)) score += 1; // "and" itself before "android"
      score += 4 * part ** W.power + (complete ? 1 : 0) + c.points / most;
      if (part) reasons.push(`words ${part.toFixed(2)}`);
    }
    if (q.phrases.length && quotes(d.text, q.phrases)) { score += 3; reasons.push("phrase"); }
    if (said) { score += matched.length ? 2.5 : 1; reasons.push("says it"); }
    const same = run && (complete || said) ? wordForWord(d) : 0;
    if (same) { score += same; reasons.push("word for word"); }
    if (q.hint && d.words.some((w) => w.startsWith(q.hint))) score += 0.3;
    if (people.length) {
      if (!d.me && people.includes(d.sender.toLowerCase())) { score += d.group ? 2.5 : 3; reasons.push(`from ${d.sender}`); }
      else if (people.includes(d.chat.toLowerCase())) { score += d.me ? 2 : 1.5; reasons.push(`with ${d.chat}`); }
      else if (d.words.some((w) => firstNames.has(w))) { score += 0.8; reasons.push("mentions"); }
      else if (!said) score -= sure.size ? W.stranger : 1; // neither by nor with that person, and it does not say the name
    }
    if (inTime) { score += 2; reasons.push("in range"); }
    else if (q.range && !said) score -= Math.min(Math.abs(d.t - q.range.start), Math.abs(d.t - q.range.end)) < 21 * DAY ? 1 : 4;
    if (q.kinds) { if (d.kinds & q.kinds) { score += W.kind; reasons.push("kind"); } else score -= 0.3; }
    // It asks for a photo, and this is one. Alone ("photo"), it lists them.
    for (const [type, much] of types) if (d.kinds & TYPE[type]) { score += much; reasons.push(type); break; }
    if (q.direction === "maybeMe") score += d.me ? 0.6 : 0;
    else if (q.direction) score += (q.direction === "fromMe") === d.me ? 0.7 : -0.7;
    // A question with the same words is near in meaning only because it asks the same, and so is one when a question was typed. Else it can be the text that is looked for.
    const asks = only(d), like = asks && (complete || asking) ? Math.min(c.near, W.full) : c.near, meant = complete && matched.length ? Math.max(like, W.full) : like;
    if (meant > 0) score += W.meaning * meant;
    if (c.near > 0) reasons.push(`meaning ${c.near.toFixed(2)}`);
    if (groups.length || q.kinds) {
      if (asks) score -= W.asks;
      score += W.says * Math.min(1, Math.max(d.inside ? 0.5 : 0, (d.words.length - 4) * 0.12)) + (d.kinds & ~32 ? 0.4 : 0);
    }
    if (d.words.length <= 1 && !d.kinds) score -= 0.8;
    score += 0.3 * Math.exp(-Math.max(0, now - d.t) / (365 * DAY));
    // none: it has nothing to do with the search. far: so little that it does not stand on the first screen.
    const strange = !said && !inTime, none = strange && !whole && (meaning?.size ? far.has(id) || !meaning.has(d.guid) : bare);
    hits.push({ doc: d, score, reasons, matched, asks, full, whole, near: c.near, byWords: score - W.meaning * meant, none, far: none || (strange && meaning?.size > 0 && part < W.half && c.near < W.weak),
      sure: (meaning?.get(d.guid) ?? 0) >= (theirs(d) || inTime ? W.shows : another ? W.sure : W.tells) }); // near enough in itself, also without a typed word
  }
  const each = falling(hits, (h) => h.score);
  if (says.size && !groups.length) { // just a name or a time: its three best texts, then those that say the word, then the rest
    const rest = each.splice(3), some = new Set(rest.filter((h) => says.has(h.doc.id)).slice(0, 10));
    each.push(...some, ...rest.filter((h) => !some.has(h)));
  }

  /** Does a text have every typed word, also in the name of a file, a title or what a photo shows? 2: just so, 1: one of them only begins a longer word, 0: no. Who and when can also be who wrote it, and its day. */
  const whole = (d) => {
    if (!says.has(d.id) && ((sure.size && !theirs(d, sure)) || (q.range && !during(d, q.range)))) return 0;
    const all = [...d.words, ...d.files.flatMap((f) => (UUID.test(f.name) ? [] : tokens(f.name)))];
    return Math.min(2, ...groups.map((g) => Math.max(g.named?.[d.id] ?? 0, ...all.map(g.fits))));
  };
  const words = (some) => [...new Set([...(q.said ?? []), ...groups.flatMap((g) => [g.term, ...(g.apart ? [g.apart.words.join(" ")] : []), ...[...g.words.keys()].filter((w) => some(g, w))])].flatMap(spellings))];
  // highlight: what was typed, however it is written. Not what only means something like it ("table" for "dinner"), and not what stands in for a slip: that would look as if it had been typed.
  return { query: q, each, whole, words: words(() => true), highlight: words((g, w) => !(g.related.get(w) <= W.close) && !g.slips.has(w)) };
}

export function damerau(a, b, limit) {
  if (Math.abs(a.length - b.length) > limit) return limit + 1;
  let pp = new Array(b.length + 1).fill(0);
  let p = Array.from({ length: b.length + 1 }, (_, j) => j);
  for (let i = 1; i <= a.length; i++) {
    const cur = [i];
    let rowMin = i;
    for (let j = 1; j <= b.length; j++) {
      const cost = a[i - 1] === b[j - 1] ? 0 : 1;
      cur[j] = Math.min(p[j] + 1, cur[j - 1] + 1, p[j - 1] + cost);
      if (i > 1 && j > 1 && a[i - 1] === b[j - 2] && a[i - 2] === b[j - 1]) cur[j] = Math.min(cur[j], pp[j - 2] + 1);
      rowMin = Math.min(rowMin, cur[j]);
    }
    if (rowMin > limit) return limit + 1;
    pp = p; p = cur;
  }
  return p[b.length];
}
