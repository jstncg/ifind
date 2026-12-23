// What a search shows: messages, links, photos and files apart. No page in here, so a script in Node can make the same lists.
import { KIND, KIND_WORDS, STOP, TYPE_WORDS, addressIn, fold, stem, talks, tokens } from "../src/lexicon.js";
import { nameParts } from "../src/query.js";
import { W, insideOf, isPhoto, nth, saysSite, saysType } from "../src/engine.js";

const URLS = /https?:\/\/[^\s<>"\u0080-\uffff]+|\bwww\.[^\s<>"\u0080-\uffff]+/gi; // Chinese words right behind a link do not belong to it
export const urlsIn = (text) => [...new Set(text.match(URLS) ?? [])].map((u) => u.replace(/[).,!?]+$/, ""));
export const MOST = 5000; // rows of one list. `total` has the whole number where it is known
const PLACE = /^https?:\/\/(maps\.apple(\.com)?\/|maps\.app\.goo\.gl|goo\.gl\/maps|(www\.|maps\.)?google\.(com|[a-z]{2}|com?\.[a-z]{2})\/maps|maps\.google\.(com|[a-z]{2}|com?\.[a-z]{2})\/|(www\.)?waze\.com\/ul|ul\.waze\.com)/i, SENT_PLACE = /\.loc\.vcf$/i;
/** Links to what two people work on together: shared from iCloud, or a document that lives on a site. Their card has the name and the sign of its app. */
const SHARED = [[/^https?:\/\/(www\.)?icloud\.com\/(notes|reminders|pages|numbers|keynote|freeform|iclouddrive|sharedalbum|photos)\b/i], [/^https?:\/\/(share|photos)\.icloud\.com\//i], [/^https?:\/\/(docs|drive|sheets|slides)\.google\.com\//i, "Google Docs"],
  [/^https?:\/\/([\w-]+\.)?notion\.(so|site)\//i, "Notion"], [/^https?:\/\/(www\.)?figma\.com\/(file|design|board|proto|slides)\//i, "Figma"], [/^https?:\/\/(www\.)?dropbox\.com\/(s|sh|scl|paper)\//i, "Dropbox"], [/^https?:\/\/(www\.)?canva\.com\/design\//i, "Canva"], [/^https?:\/\/(www\.)?miro\.com\/app\/board\//i, "Miro"]];
const ICLOUD = { notes: "Notes", reminders: "Reminders", pages: "Pages", numbers: "Numbers", keynote: "Keynote", freeform: "Freeform", iclouddrive: "iCloud Drive", sharedalbum: "Shared Album", photos: "Shared Album" };
/** {app, name} of a shared thing. Its name is behind the # of an iCloud link: "icloud.com/notes/0ab…#Korea_Trip". */
export function sharedThing(url) {
  const hit = SHARED.find(([rx]) => rx.test(url));
  if (!hit) return null;
  const what = url.match(/icloud\.com\/(\w+)/i)?.[1].toLowerCase(), app = hit[1] ?? ICLOUD[what] ?? (/\/\/photos\./i.test(url) ? "Shared Album" : "iCloud");
  let name = "";
  if (app !== "Shared Album") try { name = decodeURIComponent(url.split("#")[1] ?? "").replace(/_/g, " ").trim(); } catch { /* a broken name is no name */ }
  return { app, name: hit[1] ? "" : name };
}
/** The filters: which texts can have one, and what counts. A place is a map link, a location that was sent, or an address that was typed. */
export const TYPES = {
  links: { bits: KIND.link, is: (it) => it.url },
  photos: { bits: KIND.photo, is: (it) => it.file && isPhoto(it.file) },
  files: { bits: KIND.file, is: (it) => it.file && !isPhoto(it.file) && !SENT_PLACE.test(it.file.name) },
  places: { bits: KIND.link | KIND.file | KIND.address, is: (it) => (it.file ? SENT_PLACE.test(it.file.name) : it.address || PLACE.test(it.url)) },
};
const only = (items, type) => items.filter(TYPES[type].is).map((it) => ({ ...it, kind: type }));

/** The links, photos and files of one text, each as an item of its own. From an album only those that match, when some do. */
export function parts(d, words = null) {
  const items = [];
  if (d.kinds & KIND.link) for (const url of urlsIn(d.text)) items.push({ kind: "links", doc: d, url, inside: Object.values(d.inside ?? {}).find((x) => x.kind === "link") });
  for (const file of d.files) items.push({ kind: isPhoto(file) ? "photos" : "files", doc: d, file, inside: d.inside?.[file.key] });
  if (d.kinds & KIND.address && !items.some(TYPES.places.is) && (d.address ??= addressIn(d.text))) items.push({ kind: "places", doc: d, address: d.address });
  if (items.length < 2 || !words?.length) return items;
  const said = (it) => ` ${it.file?.name ?? ""} ${it.inside?.title ?? ""} ${it.inside?.labels ?? ""} ${it.inside?.body ?? ""}`.toLowerCase();
  const some = items.filter((it) => { const s = said(it); return words.some((w) => w.length > 2 && s.includes(w)); });
  return some.length ? some : items;
}

const cache = new WeakMap();
/** "pdf from raj", "videos of last week", "tiktok lena sent": first the ones that are just that, then the others of the list. A word for all of them ("photos", "documents", "links") says nothing here. */
function narrow(items, terms) {
  const words = terms.map(stem).filter((t) => !/^(photo|document|link)$/.test(t)), is = (it) => {
    const all = it.url ? [...tokens(it.url), ...saysSite(it.url)] : [...saysType(it.file.mime ?? ""), ...tokens(`${it.file.name} ${it.inside?.labels ?? ""}`)];
    return all.some((w) => words.includes(stem(w)));
  };
  return words.length ? [...items.filter(is), ...items.filter((it) => !is(it))] : items;
}
const VOICE = /\.(caf|m4a|amr)$/i; // Messages gives these three a type of their own, and none of its searches lists that type
/** All texts with a link, a photo or a file, newest first. A voice message is no document that one browses, but "voice memo" still finds it. */
export function typed(index, type) {
  let c = cache.get(index);
  if (!c || c.size !== index.size) cache.set(index, (c = { size: index.size }));
  return (c[type] ??= index.docs.filter((d) => d.kinds & TYPES[type].bits && parts(d).some((it) => TYPES[type].is(it) && !(type === "files" && VOICE.test(it.file.name)))).sort((a, b) => b.t - a.t));
}

/** How many photos and files a search could not look into, because they are only in iCloud. `away` has their keys. */
export function unseen(index, found, away, tab, filter) {
  if (!found?.inside || !away.size || !["all", "photos", "files"].includes(tab)) return 0;
  const { people, range } = found.q, names = new Set(people), seen = new Set();
  for (const type of tab === "all" ? ["photos", "files"] : [tab]) for (const d of typed(index, type)) {
    if ((filter && !filter(d)) || (names.size && !names.has(d.sender) && !names.has(d.chat)) || (range && (d.t < range.start || d.t >= range.end))) continue;
    for (const f of d.files) if (TYPES[type].is({ file: f }) && away.has(f.key)) seen.add(f.key);
  }
  return seen.size;
}

/** The same link, sent again and again, is one link, and so is an address: the first one stays. A photo or a document that went to several chats is its newest copy, in the place of the first one. Every location
 *  that was sent has the same name. */
const sameFile = (f) => (f?.bytes && !SENT_PLACE.test(f.name) ? `${f.name} ${f.bytes}` : null);
const once = (items) => {
  const kept = new Map(); // what it is -> its row
  items.forEach((it, i) => { const same = it.url ?? it.address?.toLowerCase() ?? sameFile(it.file) ?? i, old = kept.get(same); if (!old || (it.file && it.doc.t > old.doc.t)) kept.set(same, it); });
  return [...kept.values()];
};
export const FEW = 5; // texts before "Show More"
/** How many of them: only one, when a photo or a document has every typed word and no text does ("seat number" on a ticket). For a sentence of more than three words only those that are near in meaning: the others have nothing to do with
 *  it, and "Show More" has them. */
export const few = (messages, text = "") => { const far = text.trim().split(/\s+/).length > 3 ? messages.findIndex((m) => m.far) : -1; return messages[0]?.weak ? 1 : far > 0 ? Math.min(FEW, far) : FEW; };
const PLACE_WORDS = new Set(["address", "addresses", "addy", "location", "locations", "place", "places", "where"]); // under Locations they name the list
const SCREENS = 30; // texts of the first screen or two
/** "what's the password again" ten times would hide the answer: the same text comes once in the first rows, its repeats right after them. */
function onceFirst(hits) {
  const seen = new Set(), top = [], rest = [];
  for (const h of hits) { const t = top.length < SCREENS && sameAs(h.doc); if (t && !seen.has(t)) { seen.add(t); top.push(h); } else rest.push(h); }
  return [...top, ...rest];
}
const own = (d) => (d.kinds & KIND.link ? d.text.replace(URLS, "") : d.text).trim();
const sameAs = (d) => (own(d) ? d.text.trim().toLowerCase() : d.guid); // the same words with another link are another text

/** The newest texts that pass, and how many there are. */
function latest(index, test, names = new Set()) { // names: only texts of these people can pass
  const all = names.size ? Array.from(new Set([...names].flatMap((n) => index.theirs.get(n) ?? [])), (id) => index.docs[id]) : index.docs, some = all.filter((d) => test(d) && (!d.kinds || own(d))), total = some.length;
  return Object.assign(byTime(some, MOST).map((doc) => ({ kind: "messages", doc })), { total });
}

const newest = (x, y) => y.t - x.t || y.pos - x.pos; // texts of the same second in the order of the chat
/** The newest first, `most` of them. They mostly come in the order of time already, one way or the other, and to look is much cheaper than to sort. */
function byTime(list, most = Infinity) {
  if (list.length > most) { const least = nth(list.map((d) => d.t), list.length - most); list = list.filter((d) => d.t >= least); }
  if (!list.every((d, i) => !i || newest(list[i - 1], d) <= 0)) { if (list.every((d, i) => !i || newest(d, list[i - 1]) < 0)) list.reverse(); else list.sort(newest); }
  return list.length > most ? list.slice(0, most) : list;
}
const LETTER = /[\p{L}\p{N}]/u, SIGN = /[\p{sc=Han}\p{sc=Hiragana}\p{sc=Katakana}]/u; // each sign of Chinese or Japanese can be a word
const inWord = (c) => (c < "\x80" ? (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || (c >= "0" && c <= "9") : LETTER.test(c));
/** Can a word end between these two? Chinese and Japanese have no space around a name: "\u5e26Priya\u4e5f\u53ef\u4ee5" has the whole word Priya. */
const edge = (a, b) => !inWord(a) || !inWord(b) || SIGN.test(a) || SIGN.test(b);
const HAN = "[\\p{sc=Han}\\p{sc=Hiragana}\\p{sc=Katakana}]", BEFORE = `(?:(?<![\\p{L}\\p{N}])|(?<=${HAN}))`, AFTER = `(?:(?![\\p{L}\\p{N}])|(?=${HAN}))`; // the same, around a word in an expression
/** Without accents, and with one kind of apostrophe. Capitals stay. Korean comes in its single letters: the first two signs of \uc0ac\ub791\ud574 are typed as \uc0ac\ub77c for a moment. */
const KOREAN = /[\uac00-\ud7a3]/, plain = (text) => { if (!/[\u0080-\uffff]/.test(text)) return text; const bare = fold(text).replace(/\u2019/g, "'"); return KOREAN.test(bare) ? bare.normalize("NFD") : bare; };
/** Does a word of this text begin with the typed letters? As in Messages it may go on ("easys", "easygoing"), and it also begins at a capital inside another one (MacBook) and between a digit and a letter (7pm).
 *  typed: as it was typed, with its sign: "i'd" and "7:30", also an emoji. raw: its letters without the sign. The same whole word may have another sign or none: "dont" is don't, "wifi" wi-fi, and "7:30" is also 7.30 and 730.
 *  But only the whole word: "i'd" is no idea, and "2.8" no 28th. Nothing typed: the second word of a short form like omw, which the first one has with it. */
const begins = (text, word) => !word.typed || places(plain(text), word, true).length > 0;
/** A whole word with a sign in it or without: "wifi" is also wi-fi, "dont" don't, "730" 7:30, and "7pm" 7 pm. */
const joinedRx = new Map(), joinedWord = (whole) => {
  if (joinedRx.size > 500) joinedRx.clear();
  const sign = "[^\\p{L}\\p{N}\\s]{0,2}", noon = /^\d+[ap]m$/.test(whole);
  return joinedRx.get(whole) ?? joinedRx.set(whole, new RegExp([...whole].map((c, i, all) => c + (i === all.length - 1 ? "" : noon && i === all.length - 3 ? `(?: |${sign})` : sign)).join(""), "gu")).get(whole);
};
/** Where they stand: [from, to] of each one, or only of the first. text: from `plain`. */
function places(bare, { raw, typed }, first = false) {
  const low = bare.toLowerCase(), whole = raw.join(""), out = [];
  for (let i = low.indexOf(typed); i >= 0; i = low.indexOf(typed, i + 1)) {
    const a = bare[i - 1] ?? " ", b = bare[i];
    if (edge(a, b) || (/\p{Lu}/u.test(b) && /\p{Ll}/u.test(a)) || /\d/.test(a) !== /\d/.test(b)) { out.push([i, i + typed.length]); if (first) return out; }
  }
  if (whole.length < 2 || (raw.length > 1 && /^\d$/.test(raw.at(-1)))) return out;
  for (const m of low.matchAll(joinedWord(whole))) { const from = m.index, to = from + m[0].length; if (!edge(low[from - 1] ?? " ", low[from]) || !edge(low[to - 1], low[to] ?? " ")) continue; out.push([from, to]); if (first) return out; }
  return out;
}
/** Signs that say something: with them a text is another one. The last ones hold an emoji of several parts together, or a digit in a frame. */
const SIGNS = /[$\u20ac\u00a3\u00a5\u20b9%#@&+*=<>~^|\u00a7\u2116\u2190-\u21ff\u2713\u2714\u2605\u2606\u200d\u20e3]|:-?[()DP]|;-?\)/;
/** Does this text have these signs and letters as they were typed? With or without a space between them: "40 \u20ac" is also 40\u20ac. */
function asItStands(typed) {
  const flat = (some) => plain(some).toLowerCase().replace(/\ufe0f/g, ""), all = [...flat(typed).trim()], rx = new RegExp(`${inWord(all[0] ?? " ") ? BEFORE : ""}${all.map((c, i) => (/\s/.test(c) ? "\\s*" : c.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + (/\s/.test(all[i + 1] ?? " ") || inWord(c) === inWord(all[i + 1]) ? "" : "\\s*"))).join("")}${inWord(all.at(-1) ?? " ") ? AFTER : ""}`, "u");
  return (text) => rx.test(flat(text));
}
const wordsIn = (text) => text.match(/[\p{L}\p{N}]+(?:['\u2019][\p{L}\p{N}]+)*/gu)?.length ?? 0;
/** The words in the order in which they were typed: "on monday" stands side by side, and its small word was read last. */
const asOrdered = (text, words) => { const all = plain(text).toLowerCase(), at = (w) => all.indexOf(w.typed); return words.sort((a, b) => at(a) - at(b)); };
const CLOSE = 5; // so many other words may stand between the typed ones
const ABROAD = /[\u00aa\u00b5\u00ba\u00c0-\u1fff\u2070-\u218f\u2c00-\ud7ff\uf900-\uffff]/; // a letter that is not plain English, also one with an accent
/** Three quick tests for the very words, side by side, in a text of plain English letters: `some` lets a few more through and is made to go over all texts, `just` is exact, and `also` too, with signs in a word as `joinedWord` has them (I'm for "im").
 *  Null when a word can be written in several ways, or be who wrote it. */
const quick = new WeakMap(), quickly = (words) => {
  if (!quick.has(words)) {
    const inOrder = (all) => all.join("(?![a-z0-9])[^a-z0-9]*") + "(?![a-z0-9])", run = inOrder(words.map((w) => w.typed)), sign = "[^a-z0-9\\s]{0,2}";
    const signs = inOrder(words.map(({ typed }) => [...typed].map((c, i, all) => c + (i === all.length - 1 ? "" : i === all.length - 3 && /^\d+[ap]m$/.test(typed) ? `(?: |${sign})` : sign)).join("")));
    quick.set(words, words.length && words.every((w) => !w.by && /^[a-z0-9]+$/.test(w.typed) && w.raw.join() === w.typed) ? { some: new RegExp(run, "i"), just: new RegExp(`(?:^|[^a-z0-9])${run}`, "i"), also: new RegExp(`(?:^|[^a-z0-9])${signs}`, "i") } : null);
  }
  return quick.get(words);
};
/** How exactly a text has the typed words. 0: the very words, side by side and in the typed order. 1: the very words, close together. 2: they begin a word there, side by side or close ("easys", "dinnertime"). 3: far apart.
 *  The same word: "im" is I'm, and "mom" stands in mom's. own: is it so that a word needs no place in the text, because it says who wrote it or when? */
function groupOf(text, words, own = () => false) {
  if (quickly(words)?.just.test(text) && !/[\u0080-\uffff]/.test(text)) return 0;
  const bare = plain(text), needs = words.filter((w) => w.typed), more = needs.filter((w) => !own(w)), its = more.length ? more : needs;
  const all = its.map((w) => places(bare, w).map(([from, to]) => ({ from, to, same: edge(bare[from - 1] ?? " ", bare[from]) && edge(bare[to - 1], bare[to] ?? " ") }))).filter((l) => l.length), same = all.map((l) => l.filter((p) => p.same));
  if (!all.length) return 0;
  const runs = (from, i) => i === same.length || same[i].some((p) => p.from >= from && !LETTER.test(bare.slice(from, p.from)) && runs(p.to, i + 1));
  if (same[0].some((p) => runs(p.to, 1))) return 0;
  if (all.length === 1) return same[0].length ? 0 : 2;
  /** The fewest other words between them, where they stand closest together. */
  const between = (lists) => {
    let least = lists.every((l) => l.length) ? 1e9 : Infinity; const last = [];
    for (const [p, which] of lists.flatMap((l, i) => l.map((p) => [p, i])).sort(([a], [b]) => a.from - b.from)) {
      let to = p.to; while (!edge(bare[to - 1], bare[to] ?? " ")) to++; // to the end of the word that begins so
      last[which] = [p.from, to];
      if (Object.keys(last).length < lists.length) continue;
      const some = [...new Map(last.map((l) => [l[0], l])).values()], window = bare.slice(Math.min(...some.map((l) => l[0])), Math.max(...some.map((l) => l[1])));
      least = Math.min(least, wordsIn(window) - some.reduce((n, l) => n + wordsIn(bare.slice(...l)), 0));
    }
    return least;
  };
  return between(same) <= CLOSE ? 1 : between(all) <= CLOSE ? 2 : 3;
}
/** All that can be read of a text and of what it brings: the title of a link, the name of a file, the beginning of what stands in it. */
const allOf = (d) => [d.text, ...Object.values(d.inside ?? {}).flatMap((x) => [x.title, x.site, x.labels, x.body?.slice(0, 2000)]), ...d.files.map((f) => f.name)].filter(Boolean).join(" \u00b7 ");
/** The card of a place does not show its address on the internet: "ma" is not there only because that begins with "maps.". The whole word "maps" is. */
const unseenIn = (d, words) => { const all = allOf(d), bare = plain(all.replace(URLS, " ")), urls = plain(urlsIn(d.text).join(" ")); return words.some((w) => w.typed && !w.by?.(d) && !places(bare, w, true).length && places(urls, w, true).length > 0 && groupOf(urls, [w]) > 0); };
/** Does it have each of these words, or say who and when? */
const hasAll = (d, words) => { const bare = plain(allOf(d)); let one = false; for (const w of words) if (w.typed) { if (places(bare, w, true).length) one = true; else if (!w.by?.(d)) return false; } return one; };
/** The letters that a text has to have for these words, the longest first. */
const needles = (words) => words.filter((w) => !w.by).flatMap((w) => (w.typed.includes("'") || !w.raw.length ? [w.typed] : w.raw)).sort((a, b) => b.length - a.length);
const lettersIn = (some) => new RegExp(some.replace(/[.*+?^${}()|[\]\\]/g, "\\$&").replace(/'/g, "['\u2019]"), "i");
const before = new WeakMap(); // index -> the texts that had the letters of the last searches
/** Shows `see` each text that has the longest of the words, the newest first, until it says true. To go through all of them takes 25 ms when there are 170,000. But who types one letter more looks for a part of what was just
 *  found: "resta" stands in every text with "restau". */
function look(index, words, see) {
  const all = needles(words), [one] = all, dated = index.byDate;
  if (!one || KOREAN.test(one.normalize("NFC"))) { for (let i = dated.length - 1; i >= 0; i--) if (see(dated[i])) return; return; }
  const rx = lettersIn(one), hits = [];
  let known = before.get(index), from = null;
  if (known?.size !== index.size) before.set(index, (known = { size: index.size, lists: new Map() })); // a new text came in
  for (const [letters, list] of known.lists) if (one.includes(letters) && !(from?.length <= list.length)) from = list;
  for (let n = from?.length ?? dated.length, i = 0; i < n; i++) { const d = from ? from[i] : dated[n - 1 - i]; if (rx.test(d.text)) { hits.push(d); if (see(d)) return; } }
  if (hits.length > 20000) return;
  known.lists.delete(one); known.lists.set(one, hits);
  if (known.lists.size > 8) known.lists.delete(known.lists.keys().next().value);
}
/** [the texts that have all of these words, and those that are close: they say one of them in another way ("tonite" for tonight), in another form (went for go), or inside a longer word (uneasy for easy)]. Each the newest first, and it does not
 *  matter where in the text the words stand. In the first group each typed word begins a word of the text itself, as in Messages. "there" is no hit for here: there would be three times as many of them as of the word itself.
 *  words: {word, raw, by, who}. raw: the letters that were typed, see begins. by: a text also has a word that is the name of who wrote it, or its time: "maya dinner" is what others say about a dinner with Maya, and what she says about one.
 *  typed: the same words, not read as a name or a time: "10/12" is also oct 12, and "x.com" twitter. together: what was typed without a space between, as "30min", stands without a word between in the close ones too. */
function saying(index, typed, words, { together, filter, forms }) {
  // "got a haircut" says both words of "hair cut", one after the other.
  const joint = index.joint(typed), its = (d) => (joint.size && d.words.some((w) => joint.has(w)) ? d.words.flatMap((w) => joint.get(w) ?? [w]) : d.words);
  /** Do these words stand one after the other? The last one that was typed may be the beginning of a longer one. */
  const run = (all, list) => all.some((_, i) => list.every((w, k) => all[i + k] === w || (list === together.at(-1) && k === list.length - 1 && all[i + k]?.startsWith(w))));
  const joins = (d) => together.every((c) => c.length < 2 || !c.every((w) => typed.includes(w)) || run(its(d), c));
  // Each word stands in the text, or says who wrote it or when. At least one stands there: "maya" is not all that she wrote.
  const says = (d) => { let one = false; for (const w of words) if (begins(d.text, w)) one = true; else if (!w.by?.(d)) return false; return one; };
  const all = [], there = new Set();
  // More than the list can hold ("to", with every "today" and "tomorrow"): from there on only the very words count, down to the first text. So the exact ones are all there, and their number is right.
  const known = new Map(), very = (d) => { const g = groupOf(d.text, words, (w) => w.by?.(d)); known.set(d, g); return g === 0; }, { some: near, also } = quickly(words) ?? {}; let exact = null;
  look(index, words, (d) => {
    if ((exact && near && !near.test(d.text)) || (filter && !filter(d)) || !says(d)) return false;
    if (exact) { if (very(d)) exact.push(d); } else { all.push(d); there.add(d); if (all.length === MOST) exact = all.filter(very); }
    return exact?.length >= MOST;
  });
  if (exact) {
    // "im" is also I'm, and "cafe" café. `look` goes by the letters, and only the index knows that. known: those that it has judged. Without `near` it has judged all that have the letters.
    const [one] = needles(words), word = words.find((w) => !w.by && (w.raw.includes(one) || w.typed === one))?.word, rx = lettersIn(one ?? ""), list = index.postings.get(word) ?? [], full = exact.length >= MOST ? exact.at(-1).t : -Infinity;
    for (let i = 0; i < list.length; i += 2) {
      const d = index.docs[list[i]]; if (d.t < full || known.has(d) || (filter && !filter(d))) continue;
      if (near && !ABROAD.test(d.text) ? also.test(d.text) : (near || !rx.test(d.text)) && says(d) && very(d)) { exact.push(d); known.set(d, 0); }
    }
    return [Object.assign(byTime([...exact, ...all.filter((d) => known.get(d)).slice(0, Math.max(0, MOST - exact.length))], MOST), { known }), []]; // known: their groups
  }
  const ones = (list) => list.map((w, i) => ({ ...w, forms: [...[...joint].filter(([, two]) => two.includes(w.word) || (i === list.length - 1 && two[1].startsWith(w.word))).map(([word]) => word), ...(forms ? [...index.forms(w.word), ...index.inside(w.word)] : [])] }));
  const other = new Set(having(index, ones(words))), close = [];
  if (words.length !== typed.length || words.some((w, i) => w.word !== typed[i])) for (const d of having(index, ones(typed.map((word) => ({ word }))))) other.add(d);
  for (const d of other) if (!there.has(d) && (!filter || filter(d))) { if (says(d)) all.push(d); else if (joins(d)) close.push(d); } // "cafe" says café, and only the index knows that
  if (all.length > MOST) { // so many say "I'm": here too the very words first, and then the others
    const more = []; exact = [];
    for (const d of byTime(all)) { if (exact.length === MOST) break; (very(d) ? exact : more).push(d); }
    return [Object.assign(byTime([...exact, ...more.slice(0, MOST - exact.length)]), { known }), byTime(close, MOST)];
  }
  return [byTime(all, MOST), byTime(close, MOST)]; // when no text has them all, the close ones still have a heading of their own
}
/** The texts where this stands, written together or apart: "iphone15" and "iPhone 15", "covid19" and "covid-19", "730" and "7:30". The last word may be the beginning of a longer one. */
function joined(index, key) {
  const stands = (words) => words.some((w, i) => { for (let s = "", k = i; k < words.length; k++) { if ((s += words[k]).startsWith(key)) return true; if (!key.startsWith(s)) return false; } return false; });
  const ids = new Set(); // its first word is a beginning of the key, or begins with it
  for (const w of [...Array.from(key, (_, i) => key.slice(0, i + 1)), ...index.withPrefix(key, 2000)]) { const list = index.postings.get(w) ?? []; for (let k = 0; k < list.length; k += 2) ids.add(list[k]); }
  return Array.from(ids, (id) => index.docs[id]).filter((d) => stands(d.words));
}
/** The texts that have all these words, where at least one is more than who wrote it and when. */
function having(index, words) {
  const step = new Uint16Array(index.docs.length), all = []; // step: how many of the words a text has so far. all: the texts that have all
  words.forEach(({ word, raw, by, who, forms = [] }, i) => {
    const has = (id) => { if (step[id] === i && ++step[id] === words.length) all.push(id); };
    for (const w of new Set([...index.withPrefix(word, Infinity), ...(raw?.length === 1 ? index.withPrefix(raw[0], Infinity) : []), ...forms])) { const list = index.postings.get(w) ?? []; for (let k = 0; k < list.length; k += 2) has(list[k]); }
    if (who) { for (const name of who) for (const id of index.theirs.get(name) ?? []) has(id); for (const l of index.chats.values()) if (l[0].group && by(l[0])) for (const d of l) has(d.id); } // also a group that they are in
    else if (by) for (const d of index.docs) if (step[d.id] === i && by(d)) has(d.id);
  });
  // The postings also have what is inside a file, and other words for the same thing. Here only what the text itself says counts.
  const says = (d, { word, raw, typed, forms }) => d.words.some((w) => w.startsWith(word) || (raw?.length === 1 && w.startsWith(raw[0])) || forms?.includes(w)) || (!!typed && begins(d.text, { raw, typed })); // "email", and it says e-mail
  return all.map((id) => index.docs[id]).filter((d) => {
    let whole = true, more = false;
    for (const w of words) { const said = says(d, w), his = !!w.by?.(d); if (!said && !his) return false; whole &&= said; more ||= !his; }
    return whole || more;
  });
}

/** "$40" is an amount: "40 bucks" and "$40.50" say it, 9:40, 6:40pm, 140 and 40 minutes do not. Null when no amount was typed. */
function amount(text) {
  const n = /(?<!\S)[$€£¥]\s?(\d[\d,]*(?:\.\d+)?)(?!\S)|(?<!\S)(\d[\d,]*(?:\.\d+)?)\s?[$€£¥](?!\S)/.exec(text)?.slice(1).find(Boolean)?.replace(/,/g, "");
  if (!n) return null;
  const [whole, cents] = n.split("."), unit = "am|pm|min|mins|minutes?|h|hrs?|hours?|days?|weeks?|months?|years?|km|m|cm|mm|ft|miles?|kg|g|lbs?|ml|gb|mb|st|nd|rd|th|people|percent";
  return new RegExp(`(?<![\\d:.,/])${whole.replace(/\B(?=(\d{3})+(?!\d))/g, ",?")}${cents ? `\\.${cents}\\d*` : "[\\d,]*(?:\\.\\d+)?"}(?!\\d|:\\d)(?:(?<=[$€£¥]\\s?[\\d.,]+)|(?!\\s*(?:%|°|(?:${unit})\\b)))`, "i"); // behind the sign any word may follow: "a $60 day pass"
}
const nothing = () => ({ people: [], messages: [], links: [], photos: [], files: [], places: [], first: 0, q: null, words: [], highlight: [], missing: [], instead: [], inside: false });

/** One letter is no search yet, it only begins a name. But a digit, an emoji and one sign of Chinese, Japanese or Korean can be a whole word. */
export const isLetter = (text) => /^(?![\p{sc=Han}\p{sc=Hiragana}\p{sc=Katakana}가-힣])\p{L}$/u.test(tokens(text).join(" "));
/** The people and groups with a part of the name that begins with this letter, or null. A part of an email does not count: nobody would see why. */
export function called(index, letter) {
  const [one] = tokens(letter), names = (n) => [n, ...(index.aliases[n] ?? []).filter((a) => !a.includes("@"))];
  const people = index.people().filter((n) => names(n).some((a) => nameParts(a).some((part) => part.startsWith(one))));
  return people.length ? { ...nothing(), people } : null;
}

/** What stands between two spaces, as it is looked for: without the signs around it, and an emoji without its color. */
const asTyped = (some) => plain(some.toLowerCase()).replace(/[\uFE0F\u{1F3FB}-\u{1F3FF}]/gu, "").replace(/^[^\p{L}\p{N}\p{ExtPict}]+|[^\p{L}\p{N}\p{ExtPict}]+$/gu, "");
/** What is looked for: each typed word with its letters, and who or when it can be too. members: who is in a group. "maya dinner" is also what others say about a dinner in a group with Maya, as in Messages. of: the word that is meant. A name alone is only a word. every: also the small ones that belong to a time or a name, as the "on" of "on monday". */
function sought(q, { members = {}, loose: half = false, alone = false, day = null, of = (w) => w, every = false } = {}) {
  const letters = (some) => fold(some.toLowerCase()).replace(/['\u2019]/g, "").match(/[\p{L}\p{N}]+/gu) ?? [], all = letters(q.raw), raws = new Map();
  const read = !alone && q.read.length && !(q.read.length === 1 && q.read[0].who) ? q.read : tokens(q.raw).map((word) => ({ word })), kept = new Set(read.map((r) => r.word)), named = new Set(read.filter((r) => r.who).map((r) => r.word)), said = new Set(tokens(q.raw)), loose = [];
  // "tonite" is the word tonight. What has a sign in it, or is several words ("7:30", "omw", "30min"), is looked for as one thing: its letters belong to the first of its words.
  const chunks = q.raw.trim().split(/\s+/), more = chunks.length > 1; // "u" beside another word is you
  for (const chunk of chunks) {
    const words = more ? tokens(`x ${chunk}`).slice(1) : tokens(chunk), raw = letters(chunk), part = words.some((w) => kept.has(w)) && (words.some((w) => named.has(w)) || !words.every((w) => kept.has(w)));
    words.forEach((w, i) => { if (!raws.has(w)) raws.set(w, part && kept.has(w) ? { raw: [w], typed: w } : i ? { raw: [], typed: "" } : { raw, typed: asTyped(chunk) || w }); }); // part: of a link only the name of the video, and a name in it stands for who wrote
    if (!words.some((w) => said.has(w))) loose.push(chunk); // "30 min": behind a number that is the word minutes
  }
  const spread = (word) => { for (let i = 0; i < all.length; i++) for (let k = i + 1, s = all[i]; k <= all.length && word.startsWith(s); s += all[k++]) if (s === word) return all.slice(i, k); return null; }; // "7 pm" is the word 7pm
  const strange = !read.some((r) => raws.has(r.word) || spread(r.word)) ? q.raw : loose.join(" "); // "x.com" is read as twitter, and stands there as x.com
  const lettersOf = (word) => { const known = raws.get(word), raw = spread(word); return known ?? (raw ? { raw, typed: raw.join(" ") } : asTyped(strange) ? { raw: letters(strange), typed: asTyped(strange) } : { raw: [word], typed: word }); }, rest = every ? tokens(q.raw).filter((word) => /^\p{L}+$/u.test(word) && !read.some((r) => r.word === word)).map((word) => ({ word })) : [];
  const twice = new Set(chunks.map((c) => tokens(c)).filter((w) => w.length > 1 && new Set(w).size === 1).map(([w]) => w)); // "50/50" is one thing, and not 50 two times
  return [...read.filter((x, i) => !twice.has(x.word) || read.findIndex((y) => y.word === x.word) === i), ...rest].map(({ word, who: all, when }) => {
    // Beside other words only a whole name says who: "my she" does not mean Shelley. half: the ones that a word only begins, too.
    const its = all && [...all].filter((n) => half || q.sure.includes(n) || nameParts(n).includes(word)), who = its?.length ? new Set(its) : null;
    const by = when ? day : who && ((d) => who.has(d.sender) || who.has(d.chat) || (d.group && !!members[d.chatId]?.some((n) => who.has(n)))); return by ? { word, ...lettersOf(word), by, who: when ? null : who } : { word: of(word), ...(of(word) === word ? lettersOf(word) : { raw: [of(word)], typed: of(word) }) }; });
}
/** A word is a word first, also when it means a time: "today" is every text that says it, and the time is only an offer (offer). When no text has all the words ("dinner last week"), or he chose the time, the time counts by itself.
 *  time: true, you chose it. false: you turned it off. */
export function understood(index, text, filter = null, time = null) {
  const q = index.parse(text);
  if (!q.range || time) return q;
  const words = index.parse(text, Date.now(), false), find = sought(words, { members: index.members });
  let some = time === false;
  if (!some) look(index, find, (d) => (some = (!filter || filter(d)) && find.every((w) => w.by?.(d) || begins(d.text, w))));
  return some ? Object.assign(words, { offer: q.range }) : q;
}
/** filter: a test on a text, from the pills. type: "all", or the one list that is shown. time: see understood. */
export function collect(index, text, filter = null, time = null) {
  const out = nothing();
  if (!text) {
    out.messages = latest(index, filter ?? (() => true));
    for (const type of Object.keys(TYPES)) out[type] = once(typed(index, type).filter((d) => !filter || filter(d)).flatMap((d) => only(parts(d), type)));
    return out;
  }
  const q = understood(index, text, filter, time);
  q.filter = filter;
  // Just a name, also half typed ("maya ch"): that person. One word more ("maya wifi") and it is a search for a text.
  text = q.raw; // "wifipassword" became "wifi password"
  const written = tokens(text), named = (name) => { const parts = [name, ...(index.aliases[name] ?? [])].flatMap(nameParts); return written.every((w) => parts.some((p) => p.startsWith(w))); };
  const at = text.trim().toLowerCase(), owners = at.includes("@") ? [...new Set([...index.chats.values()].filter((l) => !l[0].group && l[0].handle?.toLowerCase().startsWith(at)).map((l) => l[0].chat).concat(Object.keys(index.aliases).filter((n) => index.aliases[n].some((a) => a.toLowerCase().startsWith(at)))))] : [];
  const byName = owners.length ? owners : q.people.filter(named); // "sarah miller" is not Sarah Kim
  if (!q.phrases.length && !q.range) out.people = byName.length ? byName : q.terms.length && !(q.read.length === 1 && q.read[0].who) ? [] : q.people;
  // Not a name alone: the words of a group's name, and a word that only begins somebody's name ("car", Carl). They are words like any other.
  const last = written.at(-1) ?? "", spelled = (n) => { const all = [n, ...(index.aliases[n] ?? [])].flatMap(nameParts); return written.every((w) => all.includes(w)); };
  const alone = out.people === byName && byName.some((n) => !index.groups?.has(n) && (last.length < 2 || !index.postings.has(last) || spelled(n)));
  // "alex" is Alex, and maybe the beginning of Alexandra: she is shown after him, but her texts do not count as his.
  if (out.people === byName && byName.length && !owners.length) out.people = [...byName, ...index.people().filter((n) => !byName.includes(n) && !index.groups?.has(n) && named(n))];
  // A name alone needs no search: its lists are the texts that say it, and what came from that person.
  const found = alone ? { each: [], highlight: [...new Set([...(q.said ?? []), ...q.terms, ...written])] } : index.search(q), words = [...(found.words ?? found.highlight), ...(q.terms.includes("twitter") ? ["x.com"] : [])]; // words: all that count for a hit. highlight: those that are lit
  Object.assign(out, { q, words, highlight: q.terms.includes("twitter") ? [...found.highlight, "x.com"] : found.highlight });
  // An address or a number asks for exactly that: what has all of it, and not only a part of one of its words.
  if (q.exact && q.terms.length && (!/\p{L}/u.test(text) || q.people.every((n) => index.groups?.has(n)))) { // the mail address of a contact is the contact
    const all = q.terms.filter((t) => !/^(https?|www)$/.test(t));
    found.each = found.each.filter((h) => all.every((t) => h.matched.includes(t)) && !h.reasons.includes("related"));
  }
  const sum = amount(text);
  if (sum && q.exact) found.each = found.each.filter((h) => sum.test(h.doc.text) || Object.values(h.doc.inside ?? {}).some((x) => sum.test(`${x.title ?? ""} ${x.body ?? ""}`)));
  const best = found.each[0]?.score ?? 0, bestWords = Math.max(0, ...found.each.slice(0, 500).map((h) => h.byWords)); // links, photos and files go by words
  // "links from nina", "photos last week": the words name a list, not something in it.
  const kinds = q.terms.map((t) => Object.entries(TYPE_WORDS[t] ?? {}).find(([, worth]) => worth > 1)?.[0]);
  // Only when there is something in it: "maya deck", and she never sent one, is a text that says deck.
  const lists1 = kinds.length && kinds.every(Boolean) ? new Set(kinds.map((k) => `${k}s`)) : null, theirs1 = (d) => (!q.people.length || q.people.includes(d.sender) || q.people.includes(d.chat)) && (!q.range || (d.t >= q.range.start && d.t < q.range.end));
  const wanted = lists1 && [...lists1].some((type) => typed(index, type).some(theirs1)) ? lists1 : null;
  const plain = (!q.terms.length || wanted) && !q.phrases.length && (q.people.length || q.range); // only a person or a date: all of theirs, newest first
  const names = new Set(alone ? byName : q.people), theirs = (d) => !names.size || names.has(d.sender) || names.has(d.chat), day = q.range && ((d) => d.t >= q.range.start && d.t < q.range.end);
  // When something has every typed word (when nothing has, W.half and W.weak in engine.js decide), what lacks one stands on the first screen only when it is near in itself: "we are closed on sunday" is no answer to "airport sunday", and "i'm so tired" none to "snow tires".
  const sure = new Set(q.sure), answers = (h) => h.full && !h.asks && (!sure.size || sure.has(h.doc.sender) || sure.has(h.doc.chat)) && (!day || day(h.doc)); // a question with all the words is no answer: "whats the gate code"
  const better = found.each.some(answers);
  const lacks = (h) => !h.full && !h.sure && !(q.terms.length > 2 && h.whole >= q.terms.length - 1), weak = (h) => better && lacks(h);
  // Every text with all the words, and those that score nearly as well as the best: with one of the words, or the answer to one that has them.
  // When those are few, the next best follow, down to a screen or two: the list ranks, it does not hide.
  const phrase = q.phrases.length > 0, texts = found.each.filter((h) => h.doc.text), fits = (h) => h.score > 0.6 * best || h.near > 0.45 ||
    (h.matched.length ? h.matched.length >= q.terms.length || h.score > 0.5 * best : (!q.terms.length && !phrase) || h.reasons.includes("says it") || (phrase && h.reasons.includes("phrase")));
  const good = new Set(texts.filter(fits)), different = new Set();
  for (const h of good) { if (different.size >= SCREENS) break; different.add(sameAs(h.doc)); }
  if (!phrase) for (const h of texts) { if (different.size >= SCREENS) break; if (h.near > 0 || h.matched.length) { good.add(h); different.add(sameAs(h.doc)); } }
  const some = texts.filter((h) => good.has(h));
  if (!written.length) some.sort((a, b) => newest(a.doc, b.doc)); // signs alone, as "!!": each text that has them is as good as the next
  out.messages = some.slice(0, MOST).map((h) => ({ kind: "messages", doc: h.doc, reasons: h.reasons, far: h.far || weak(h), weak: weak(h), none: h.none, said: h.matched.length > 0, lacks: lacks(h) }));
  if (plain) {
    const all = latest(index, (d) => theirs(d) && (!day || day(d)) && (!filter || filter(d)), names), also = day ? [] : out.messages.filter((m) => m.reasons.includes("says it") && !theirs(m.doc)).slice(0, 10);
    out.messages = Object.assign([...all, ...also], { total: all.total + also.length });
  }
  // Four groups. First the very words that were typed, side by side; for one word the texts that have it. Then the very words close together, then those that only begin a word there. In each of them the newest stands first, and
  // nothing stands between. Then all others, by how well they fit: far apart, in another form, the same meaning. On the page "Similar" stands after the first group that has a text. For a name
  // alone only the texts that say it count: what the person wrote is one click away, in the chat.
  let both = []; // the typed words, as `groupOf` reads them
  if (written.length && !(plain && wanted)) {
    const words = sought(q, { members: index.members, alone, day }), key = written.join(""), apart = q.exact && !/^\d{1,2}$/.test(key) ? joined(index, key).filter((d) => !filter || filter(d)) : [], glued = q.glued.filter((w) => !written.includes(w)); // apart: "840" stands there as 8:40
    /** The texts with these words, each read as `of` says. */
    const find = (of, loose) => saying(index, written.map(of), sought(q, { members: index.members, loose, alone, day, of }), { together: (q.exact ? [text] : text.trim().split(/\s+/)).map((c) => tokens(c).map(of)), filter, forms: !alone && !q.exact });
    const quoted = q.phrases.length > 0 && /["\u201C\u201D]/.test(text), phrased = quoted && found.each.filter((h) => h.reasons.includes("phrase") && words.every((w) => w.by?.(h.doc) || begins(h.doc.text, w))).map((h) => h.doc); // "dinner with" in quotes stands there as it was typed
    q.letters = words.filter((w) => !w.by || w.who).flatMap((w) => [...new Set([w.typed, w.raw.join("")])]).filter((r) => r && (!STOP.has(r) || !q.terms.length)); // what the page lights: "omw" as it was typed. A small word beside others is not lit
    let [said, close] = quoted ? [byTime(phrased), []] : find((w) => w);
    // "on monday" is every text with both words. Only when none has them all, the small one falls away: "texts from maya about dinner" is maya and dinner.
    const little = quoted ? [] : sought(q, { members: index.members, alone, day, every: true }).slice(words.length), all = little.length ? said.filter((d) => little.every((w) => begins(d.text, w))) : [];
    // Whether the small one counts is the same in each chat: one that no text of the chosen chat has with it can stand in another.
    let counts = all.length > 0; if (filter && little.length && !counts) look(index, words, (d) => (counts = little.every((w) => begins(d.text, w)) && words.every((w) => w.by?.(d) || begins(d.text, w))));
    if (counts) {
      const there = new Set(all), more = little.map((w) => w.word);
      close = [...said.filter((d) => !there.has(d)), ...close]; said = all; out.words = [...out.words, ...more]; out.highlight = [...out.highlight, ...more];
    }
    // What is typed is what is meant. Only a word that no text has is a typo, and the nearest one counts as typed. The page says which typed words no text has (missing), and what stands in for them (instead) gets a heading of its own: never as if
    // it had been typed.
    if (!alone && !apart.length) out.missing = [...glued, ...(said.length ? [] : words.map((w) => (w.by ? "" : w.word)).filter((w) => w.length > 1 && q.terms.includes(w) && !KIND_WORDS[w] && !TYPE_WORDS[w] && index.lacks(w) && !index.forms(w).length))];
    if (out.missing.length) out.instead = [...glued.map((w) => index.split(w, true).words.join(" ")), ...written.filter((w) => index.meant(w) !== w).map((w) => index.meant(w))];
    let its = words; // "dinnr friday" is read as dinner friday, also where the groups are made
    if (!said.length && !alone && !quoted && out.missing.length) { [said, close] = find((w) => index.meant(w)); its = sought(q, { members: index.members, alone, day, of: (w) => index.meant(w) }); }
    if (!said.length && !alone && !quoted && q.read.some((r) => r.who)) { const some = find((w) => w, true), there = new Set(some.flat()); close = [...byTime(some.flat()), ...close.filter((d) => !there.has(d))]; } // "dimi dinner", and nobody writes dimi: Dimitrios
    if (apart.length) { const there = new Set(said); close = byTime([...new Set([...close, ...apart])].filter((d) => !there.has(d))); }
    if (sum) { said = said.filter((d) => sum.test(d.text)); close = close.filter((d) => sum.test(d.text)); }
    const { known } = said; said = said.slice(0, MOST);
    const small = q.terms.length || !said.length ? [] : words.filter((w) => !w.by).map((w) => w.word); // "maya time": beside a name or a date also a small word is what one looks for
    if (small.length) { out.words = [...out.words, ...small]; out.highlight = [...out.highlight, ...small]; }
    both = quoted ? sought(q, { alone: true }) : counts ? asOrdered(text, [...words, ...little]) : its;
    const groups = [[], [], [], []];
    for (const d of said) groups[known?.get(d) ?? groupOf(d.text, both, (w) => w.by?.(d))].push(d);
    out.first = groups.slice(0, 3).findIndex((l) => l.length);
    const typed = (docs, group = 0) => docs.map((doc) => ({ kind: "messages", doc, group, reasons: ["typed"] }));
    if (plain && day && !small.length) { // only a time: every text of it, and then every other one that says it
      const there = new Set(out.messages.map((m) => m.doc));
      out.messages = typed([...there, ...said.filter((d) => !there.has(d))]); out.first = 0;
      if (time) { q.letters = []; out.highlight = []; } // you chose the day itself, and no word of it
    } else {
      // Not for "9:30" and "$2,450": their pieces, apart from each other, say nothing.
      const there = new Set([...said, ...close]), others = alone || (q.exact && q.terms.length > 1 && !/\p{L}/u.test(text)) ? [] : out.messages.filter((m) => !there.has(m.doc) && (plain || !q.terms.length || m.said || m.doc.kinds || !talks(m.doc.words))); // "sounds good" is similar to nothing
      // What is hardly near stands behind the others, so not on the first screen.
      // Until the meaning of the search is known, each typed word that a text has counts once more, and a time or an address in it does not count: "when does the plane land" is first about a flight, and not about every date.
      const meant = index.meaning.get(q.about)?.size > 0, score = new Map(found.each.map((h) => [h.doc, meant ? h.score : h.score + (h.whole ?? 0) - (h.reasons.includes("kind") ? W.kind : 0)])), rest = [...typed(groups[3], 3), ...close.map((doc) => ({ kind: "messages", doc, reasons: ["close"] })), ...others].map((m) => ({ ...m, group: 3, score: score.get(m.doc) ?? 0 }));
      out.messages = [...groups.slice(0, 3).flatMap(typed), ...onceFirst(rest.sort((a, b) => !!a.far - !!b.far || b.score - a.score || newest(a.doc, b.doc)))].slice(0, MOST);
    }
  }
  // Money, a percent, "#1", "c++", a sign alone: a text that has it as it was typed stands first, and one that has only the letters is not the same.
  if (SIGNS.test(text) && !/["\u201C\u201D]/.test(text)) {
    const has = asItStands(text), its = new Set(byTime(index.docs.filter((d) => has(d.text) && (!filter || filter(d))), MOST));
    if (its.size) {
      const others = out.messages.filter((m) => !its.has(m.doc)), some = byTime(others.filter((m) => m.group < 3).map((m) => m.doc));
      out.messages = [...[...its].map((doc) => ({ kind: "messages", doc, group: 0, reasons: ["typed"] })), ...some.map((doc) => ({ kind: "messages", doc, group: 2, reasons: ["typed"] })), ...others.filter((m) => !(m.group < 3)).map((m) => ({ ...m, group: 3 }))].slice(0, MOST);
      out.first = 0; if (!q.letters?.length) q.letters = [text.trim()];
    }
  }
  out.inside = !plain && q.terms.length > 0; // it looks for something in a text, a photo or a file
  if ((plain && wanted) || (q.terms.length && !q.people.length && out.messages.every((m) => m.none))) out.messages = []; // "buzzer", and nobody ever wrote about one: that some other text has a code in it is no answer
  // leads: the kinds that stand above the texts, when no text has all that was typed: "cat photo" asks for a photo, and "boarding pass" stands in one.
  out.leads = [];
  const asks = (t) => Object.entries(TYPE_WORDS[t] ?? {}).filter(([, worth]) => worth > 1).map(([k]) => `${k}s`), things = new Set(q.terms.flatMap(asks)), rest = q.terms.filter((t) => !asks(t).length), said1 = out.messages[0]?.reasons?.includes("typed");
  for (const [type, { bits, is }] of Object.entries(TYPES)) {
    if (plain || alone || (type === "places" && !q.phrases.length && q.terms.length && q.terms.every((t) => PLACE_WORDS.has(t)))) {
      if (wanted && !wanted.has(type)) continue;
      const inside = !names.size || day || wanted ? null : written.map((w) => insideOf(index.postings.get(w))); // also what says the name: their contact card, a page about them
      const says = (d) => !!inside && written.every((w, i) => d.words.includes(w) || d.extra.includes(w) || inside[i].has(d.id));
      const all = once(typed(index, type).filter((d) => (!filter || filter(d)) && ((theirs(d) && (!day || day(d))) || says(d))).flatMap((d) => only(parts(d, theirs(d) ? null : written), type)));
      out[type] = wanted ? narrow(all, q.terms) : all;
      continue;
    }
    const hits = found.each.filter((h) => h.doc.kinds & bits && (h.matched.length || !q.terms.length) && parts(h.doc).some(is) && !(type === "places" && unseenIn(h.doc, both))).sort((a, b) => b.byWords - a.byWords), cut = Math.max(0.6 * (hits[0]?.byWords ?? 0), 0.5 * bestWords);
    const his = (h) => things.has(type) || ((!sure.size || sure.has(h.doc.sender) || sure.has(h.doc.chat)) && (!day || day(h.doc))); // "what time does raj land": a photo of somebody else's land is no answer
    const has = (h) => rest.filter((t) => h.matched.includes(t)).length; // "screenshot of the bank transfer": one that says "transfer" is enough, because no text is a screenshot
    if (rest.length && !said1 && hits.filter(his).some((h) => (h.byWords >= cut && !h.reasons.includes("related") && has(h) === rest.length) || (things.has(type) && 2 * has(h) >= rest.length))) out.leads.push(type);
    // As with texts: first what has every typed word, in the same groups, each the newest first, and then the rest by its words. "song" is a link with that word in its title, and only
    // then every link to a site for music.
    const more = both.filter((w) => !asks(w.word).includes(type)), needs = more.length ? more : both; // "cat photo": each photo is one
    const whole = new Map(found.whole ? hits.map((h) => [h, found.whole(h.doc)]).filter(([, n]) => n) : []);
    for (const h of hits) if (!whole.has(h) && hasAll(h.doc, needs)) whole.set(h, 1); // "boarding pass" stands in the photo
    const group = new Map([...whole.keys()].map((h) => [h, groupOf(allOf(h.doc), needs, (w) => w.by?.(h.doc))]));
    out[type] = once([...[...whole.keys()].sort((a, b) => group.get(a) - group.get(b) || newest(a.doc, b.doc)), ...hits.filter((h) => h.byWords >= cut && !whole.has(h))].slice(0, MOST).flatMap((h) => only(parts(h.doc, words), type).map((it) => ({ ...it, group: both.length && !more.length ? 0 : whole.has(h) ? group.get(h) : 3, score: h.score, reasons: h.reasons, far: weak(h) && !whole.has(h) && !q.types[type.slice(0, -1)] }))));
  }
  return out;
}
