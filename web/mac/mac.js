window.__errors = [];
addEventListener("error", (e) => window.__errors.push(`${e.message} @${e.lineno}`));
addEventListener("unhandledrejection", (e) => window.__errors.push(String(e.reason?.stack ?? e.reason)));
import { MessageIndex, isPhoto } from "../src/engine.js";
import { STOP, NAMES, fold, stem, tokens as wordsIn } from "../src/lexicon.js";
import { collect, called, understood, isLetter, unseen, typed, sharedThing, parts, urlsIn, few, FEW, MOST, TYPES } from "./lists.js";
import { startAsk } from "./ask.js";

const $ = (s) => document.querySelector(s);
const [input, pills, chips, where, list] = ["#q", "#pills", "#chips", "#where", "#list"].map($);
const post = (msg) => window.webkit?.messageHandlers?.ifind?.postMessage(msg);

let index = new MessageIndex(); // first of the newest texts, then of all (readAll)
const TABS = ["all", "links", "photos", "files", "places"];
const TITLES = { all: "Messages", links: "Links", photos: "Photos", files: "Documents", places: "Locations" }; // the words of Messages
let maxRowID = 0, loading = true, percent = -1, reading = 0, away = new Set(), awayVersion = 0, locked = []; // percent: how many of the texts are in, while the older ones still come. away: photos and files that are only in iCloud. locked: what macOS keeps from iFind, "files" or "names" (Access.swift)
let tab = "all";
let tokens = [];        // the pills: {k: "from" | "in" | "date" | "group", v, label, a, b}
let found = null;       // what lists.js collected
let rows = [];          // what the arrow keys walk over, in the order on the screen
let selected = -1, touched = false, shown = 60;
let lit = null, reason = null; // finds the typed words in a text; finds any word a text can be here for, also one that only means nearly the same
// A search that led somewhere: its words, or with pills or a list also those, as JSON. Kept by the app as plain strings.
const unpack = (s) => { try { const r = JSON.parse(s); if (typeof r?.text === "string" && Array.isArray(r.pills)) return { ...r, tab: TABS.includes(r.tab) ? r.tab : "all" }; } catch { /* only words */ } return { text: String(s) }; };
const pack = (r) => (r.pills?.length || (r.tab ?? "all") !== "all" ? JSON.stringify(r) : r.text);
const sayRecent = (r) => [...(r.pills ?? []).map((t) => (t.k === "date" ? rangeLabel(t.a, t.b) : t.label)), ...(r.tab && r.tab !== "all" ? [TITLES[r.tab]] : []), r.text].join(" · ");
let recent = (Array.isArray(window.__recent) ? window.__recent : []).map(unpack);
const relatedAsked = new Map(); // word -> its answer, or that on its way

// ---------- pills: from, in, a date ----------

const nameMatch = (name, want) => {
  const w = fold(want.toLowerCase()), other = NAMES.get(w) ?? []; // from:mother is Mom
  return [name, ...(index.aliases[name] ?? [])].some((a) => {
    const n = fold(a.toLowerCase());
    return n === w || n.split(/[\s,]+/).some((part, i) => part.startsWith(w) || (!i && other.includes(part))) || (w.includes(" ") && n.includes(w));
  });
};
const dayStart = (s) => {
  const m = String(s).match(/^(\d{4})-(\d{1,2})(?:-(\d{1,2}))?$/);
  if (!m) return null;
  const d = new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3] ?? 1));
  return d.getMonth() === Number(m[2]) - 1 ? +d : null; // 2024-02-31 is not a date
};

/** One test for all pills. Two people are "either of them"; everything else must all hold. */
function filter() {
  const tests = [], of = (k) => tokens.filter((t) => t.k === k);
  const named = (want) => { const known = new Map(); return (name) => { if (!known.has(name)) known.set(name, want.exact ? name === want.v : nameMatch(name, want.v)); return known.get(name); }; };
  const from = of("from").map((t) => (t.v === "me" ? (d) => d.me : t.v === "them" ? (d) => !d.me : ((is) => (d) => !d.me && is(d.sender))(named(t))));
  const inside = of("in").map((t) => ((is) => (d) => is(d.chat) || (!t.exact && !d.me && is(d.sender)))(named(t)));
  if (from.length) tests.push((d) => from.some((t) => t(d)));
  if (inside.length) tests.push((d) => inside.some((t) => t(d)));
  for (const t of of("group")) tests.push((d) => d.group === (t.v === "groups"));
  for (const t of of("date")) tests.push((d) => d.t >= (t.a ?? -Infinity) && d.t < (t.b ?? Infinity));
  return tests.length ? (d) => tests.every((t) => t(d)) : null;
}

// ---------- search inside one chat ----------

/** The chats that you keep to. The row under the filters shows them in blue, and not the field. */
const isSpot = (t) => t.k === "in" && t.exact, spots = () => tokens.filter(isSpot);
/** with Felix, in Dinner club */
const place = (name) => `${index.chats.get(chatOf.get(name))?.[0].group ? "in" : "with"} ${first(name)}`, within = () => spots().map((t) => place(t.v)).join(" and ").replaceAll(" and with ", " and ");
/** The texts that say what was typed. */
const saying = (some) => some.messages.filter((r) => r.reasons?.includes("typed"));
/** The texts that a number counts: those of the first group. "cards" is none of them when somebody wrote "car". No number for a word that no text has ("wabu", and the list has "wbu").
 *  In very many texts the list ends at MOST. The very words are all in it then, but of the others nobody knows how many there are. */
function counted(all) {
  const typed = saying(all), first = typed.filter((r) => r.group === all.first);
  return !all.missing.length && (all.first ? typed : first).length < MOST ? first : [];
}
/** The number in the heading. In a chosen chat it is the one of that chat in the row, as soon as the search in all chats is made. */
function headed() {
  if (!spots().length || broad.key !== broadKey(query)) return counted(found).length;
  const all = counted(broad.found), names = new Set(spots().map((t) => t.v));
  if (!all.length && broad.found.first === found.first && saying(broad.found).length >= MOST) return counted(found).length; // "the", in more than MOST texts: how many there are in all chats nobody knows, but in this one
  return all.filter((r) => names.has(r.doc.chat)).length;
}
/** The time that stands in the field ("june last year"). A word is a word first: the time is a chip in front of the chats, and a click on it keeps only what is from then, or takes that back. When no text has all the words, it counts by itself.
 *  timed: what you clicked, {label, on}. It holds as long as this time stands there. A filter lists things and no words, so there a time is always one. */
let timed = null;
const labelOf = (range) => rangeLabel(range.start, range.end);
function chosenTime(text) {
  if (tab !== "all") return true;
  const range = timed && index.parse(text).range;
  if (timed && (!range || labelOf(range) !== timed.label)) timed = null; // another time, or none: what you clicked is over
  return timed?.on ?? null;
}
const timeChip = () => { const q = tab === "all" && !loading ? found?.q : null, range = q?.range ?? q?.offer; return range ? { label: labelOf(range), on: !!q.range } : null; };
function keepTime() { const { label, on } = timeChip() ?? {}; if (!label) return; timed = { label, on: !on }; kept = false; run(); input.focus(); }
/** The same search in all chats. It is made once: a search in all chats is it already, and a chosen chat only asks for it when it has none of the words, or when nobody typed for a moment. */
let broad = { key: "" }, later = 0;
const broadKey = (text) => JSON.stringify([text, tokens.filter((t) => !isSpot(t)), index.size, chosenTime(text)]);
function everywhere(text) {
  const key = broadKey(text), mine = tokens;
  if (broad.key === key) return broad.found;
  tokens = mine.filter((t) => !isSpot(t));
  const all = filter();
  tokens = mine;
  return (broad = { key, found: daysFirst(collect(index, text, all, chosenTime(text)), text) }).found;
}
/** "dinner last week": first what is from these days, and nothing else when you chose them. In one chat as in all, or the row would count older texts too. */
function daysFirst(some, text) {
  if (!some.q?.range) return some;
  const chose = chosenTime(text), near = some.messages.filter((r) => !r.far), all = near.length && !chose ? near : some.messages, its = all.filter((r) => inDays(r, some)); // a text that is only from these days has nothing to do with dinner
  some.messages = its.length && chose ? its : [...its, ...all.filter((r) => !inDays(r, some))];
  return some;
}
/** The chat that Messages shows now. It stands first in the row, also before anything is typed: you look at a chat, come here, and one click or command F searches only there. */
let openId = "", front = "", atStart = false; // atStart: does the start page have the row? Only from the first drawing on, or from the moment when iFind comes to the front: so no face ever moves under the pointer. When the answer comes too late, it has it the next time
async function askOpen() {
  try { const { id } = await (await fetch("ifind://app/api/open")).json(); if (id !== openId) { openId = id; drawOpen(); } } catch { /* then the row is as without it */ }
}
/** Not under the pointer: a press on the row must not end on another chat. */
function drawOpen() { if (down || performance.now() - movedAt < 500) setTimeout(drawOpen, 100); else if (!loading) drawSpots(); }
/** Its place is there from the first letter on, so that the list below does not move when the chats come with the second. */
const searching = () => tab === "all" && !!found && (!!found.q || isLetter(query));
/** The chats of the results, in the order in which they first stand there, but first the open one when it is among them. Also those that are only near in meaning: the list knows best what you look for, and one click leads there.
 *  Without any text ("photos from maya", or only a name) those of the photos and links, or of the person. A chosen one that has nothing stands before them. */
function withWords() {
  const by = new Map(), chosen = spots(), asks = tab === "all" && !!found?.q, known = !chosen.length || broad.key === broadKey(query), all = chosen.length && known ? broad.found : found;
  if (asks && !known && !found.elsewhere) { clearTimeout(later); later = setTimeout(() => { if (spots().length && found?.q) { const many = headed(); everywhere(query); drawSpots(); if (headed() !== many) rerun(); } }, 200); }
  const first = new Set(asks ? counted(all) : []);
  const lead = asks ? all.leads ?? [] : [], cards = (types) => types.flatMap((t) => all[t].filter((r) => !r.far)); // what stands above the texts comes first here too, and what stands below them last
  const texts = !asks || justCards(all) ? [] : all.messages; // the page shows only links, say: a chat of a text that one does not see would stand here without a reason
  if (asks) for (const r of [...cards(lead), ...texts, ...cards(TABS.slice(1).filter((t) => !lead.includes(t)))]) if (!r.none) {
    const { chat: name, chatId: id } = r.doc, c = by.get(name) ?? { name, id, n: 0 };
    if (first.has(r)) c.n++;
    by.set(name, c);
  }
  if (asks && chosen.length === 1 && by.has(chosen[0].v)) by.get(chosen[0].v).n = headed();
  if (asks && !by.size) for (const name of all.people) if (chatOf.has(name)) by.set(name, { name, id: chatOf.get(name) });
  return [...chosen.filter((t) => !by.has(t.v)).map((t) => ({ name: t.v, id: chatOf.get(t.v), n: asks && chosen.length === 1 ? headed() : 0 })), ...[...by.values()].sort((a, b) => (b.id === front) - (a.id === front)).filter((c, i) => i < 40 || chosen.some((t) => t.v === c.name))];
}
/** What the row shows: the chats of the results, whatever the letters are, and also beside the faces of people. On the start page the open chat. */
function inSight() {
  const some = loading ? [] : withWords(), open = atStart && !loading && !found?.q && index.chats.get(openId)?.[0];
  return some.length || !open ? some : [{ name: open.chat, id: openId }];
}
/** A click keeps only this chat, and one on the blue one goes back to all. With the shift key it comes beside the other. */
function keepTo(name, beside = false) {
  const was = spots().some((t) => t.v === name);
  pickedFor = found?.q ? query : null;
  if (found && !found.messages.length && found.people.includes(name)) input.value = ""; // a name alone: the chat with that person is what you want, and no text in it that says the name
  searchIn([...tokens.filter((t) => !isSpot(t) || (beside && t.v !== name)), ...(was ? [] : [{ k: "in", v: name, exact: true, label: first(name) }])]);
}
const allChats = () => searchIn(tokens.filter((t) => !isSpot(t)));
let pickedFor = null; // the words that stood there when you picked it
/** From one chat to the next the words stay, and each list stands where you left it: you go back and forth between two people. The drawn list is kept too, as long as the same words stand there and no text came in. */
const leftAt = new Map();
let leftFor = "";
function searchIn(now) {
  const words = () => JSON.stringify([input.value.trim(), tokens.filter((t) => !isSpot(t)), chosenTime(input.value.trim()), tab]), chats = () => spots().map((t) => t.v).join("\n"), drawn = () => `${index.size} ${innerWidth}`;
  if (leftFor !== words()) { leftAt.clear(); leftFor = words(); }
  if (found) leftAt.set(chats(), { shown, top: list.scrollTop, rows, drawn: drawn(), nodes: [...list.childNodes] });
  tokens = now;
  kept = false;
  run();
  const was = found && leftFor === words() && leftAt.get(chats());
  if (was) {
    if (was.shown > shown) {
      shown = was.shown;
      if (was.drawn === drawn()) { rows = was.rows; headings(); near.disconnect(); list.replaceChildren(...was.nodes); shownHTML.delete(list); } else { relay(); draw(true); }
    }
    list.scrollTop = was.top;
    watch(); // the pictures of the old cards that nobody had asked for yet
    filmLengths();
  }
  input.focus();
}
// A mouse has only one wheel, and it turns this row too.
where.addEventListener("wheel", (e) => { if (e.deltaX || !e.deltaY || where.scrollWidth <= where.clientWidth) return; e.preventDefault(); where.scrollBy({ left: e.deltaY, behavior: "instant" }); }, { passive: false });
/** Somebody who is not in Contacts is a number. Its end tells it from the next one: +1 (416) 555-0199 is "555-0199" in the row, and whole in the list. "" when it is a name, or a group that is called 2024. */
const numberOf = (name) => (/^[+(]?\d[\d\s().-]*$/.test(name) && !index.groups?.has(name) ? name.split(" ").reduceRight((end, part) => (end.replace(/\D/g, "").length < 6 ? `${part} ${end}`.trim() : end), "") : "");
let rowFor = "";
function drawSpots() {
  const some = inSight(), time = timeChip(), ask = (tab === "all" && !loading && found?.q && questions.offer?.(query)) || ""; // a whole sentence is rather something for Ask. It stands here, because this line is always there: above the results it would push them down
  const fresh = put(where, (ask ? `<button class="spot asks" data-ask title="${esc(`Ask: ${ask}`)}" tabindex="-1"><span>Ask: ${esc(ask)}</span><kbd>⌥↩</kbd></button>` : "") + (time ? `<button class="spot time${time.on ? " on" : ""}" data-time title="${time.on ? "Search all times again" : `Only ${esc(time.label)}`}" aria-pressed="${time.on}" tabindex="-1"><span>${esc(time.label)}</span></button>` : "") + some.map((c) => { const on = spots().some((t) => t.v === c.name), number = numberOf(c.name); return `<button class="spot${on ? " on" : ""}${number ? " number" : c.name in firstNames ? " first" : ""}" data-in="${esc(c.name)}" title="${esc(on ? "Search all chats again" : `Only ${place(c.name)}`)}" aria-pressed="${on}" tabindex="-1">${number ? "" : avatarOf(c.id, c.name)}<span>${esc(number || first(c.name))}</span>${c.n ? `<em>${c.n.toLocaleString()}</em>` : ""}</button>`; }).join(""));
  where.hidden = !some.length && !time && !ask && !(atStart && loading) && !searching(); // while the texts come in, its place waits, and so it does when no chat has the letters: nothing jumps between two of them
  fitSpots();
  if (rowFor !== query) { rowFor = query; where.scrollTo({ left: 0, behavior: "instant" }); } // other words: the row begins at its beginning again
  const on = fresh && [...where.querySelectorAll(".spot.on")].at(-1), box = on && on.getBoundingClientRect(), row = on && where.getBoundingClientRect();
  if (on && (box.left < row.left || box.right > row.right - 14)) where.scrollTo({ left: on.offsetLeft - where.offsetLeft - (where.clientWidth - box.width) / 2 }); // to the middle: then one sees who stands beside it
}

/** The first four are whole in sight. When they are too wide together, the names of groups and shops get shorter, but each keeps six letters. A first name, a number and a time are never cut: then the last one runs out at the edge. */
function fitSpots() {
  where.style.removeProperty("--most");
  const four = [...where.children].slice(0, 4), cut = (el) => !el.matches(".asks, .time, .number, .first"), names = four.filter(cut).map((el) => el.offsetWidth).sort((a, b) => a - b), style = getComputedStyle(where);
  let room = where.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight) - (four.length - 1) * parseFloat(style.columnGap);
  for (const el of four) if (!cut(el)) room -= el.offsetWidth;
  for (const [i, w] of names.entries()) { const each = room / (names.length - i); if (w > each) { where.style.setProperty("--most", `${Math.max(96, Math.floor(each))}px`); return; } room -= w; }
}

const FILTER = /\b(from|with|in|has|after|before):\S/i;
/** from:maya in:trip has:link after:2026-01-01 in the field become pills, once a space follows. */
function takeTyped(all = false) {
  const rx = new RegExp(`(?<!\\S)(from|with|in|has|after|before):("[^"]*"|[^\\s"]+)${all ? "(?=\\s|$)" : "(?=\\s)"}`, "gi");
  let took = false;
  const rest = input.value.replace(rx, (whole, k, v) => {
    v = v.replace(/^"|"$/g, "").trim(); k = k.toLowerCase();
    const type = { link: "links", photo: "photos", image: "photos", picture: "photos", file: "files", attachment: "files", pdf: "files", document: "files", doc: "files", location: "places", place: "places" }[v.toLowerCase().replace(/s$/, "")];
    if (k === "has") { if (!type) return whole; tab = type; }
    else if (k === "after" || k === "before") { const t = dayStart(v); if (t == null) return whole; addToken({ k: "date", [k === "after" ? "a" : "b"]: t }); }
    else if (k === "in" && /^(groups|dms)$/i.test(v)) addToken({ k: "group", v: v.toLowerCase(), label: v.toLowerCase() === "groups" ? "in groups" : "in 1:1 chats" });
    else { if (/^(me|them)$/i.test(v)) v = v.toLowerCase(); addToken({ k: k === "from" ? "from" : "in", v, label: `${k} ${v}` }); }
    took = true;
    return "";
  });
  if (took) input.value = rest.replace(/^\s+/, "").replace(/\s+/g, " ");
}

function addToken(t) {
  if (t.k === "date") {
    const old = tokens.find((x) => x.k === "date");
    if (old && (t.a == null || t.b == null)) t = { ...old, ...t };
    tokens = tokens.filter((x) => x.k !== "date");
    t.label = rangeLabel(t.a, t.b);
  }
  if (!tokens.some((x) => x.k === t.k && x.v === t.v && x.label === t.label)) tokens.push(t);
}

// ---------- search ----------

const active = () => !!(input.value.trim() || tokens.length || tab !== "all");
const keyOf = (r) => (r ? `${r.kind}|${r.doc?.guid ?? r.id ?? r.name ?? r.text ?? ""}|${r.url ?? r.address ?? ""}|${r.file?.id ?? ""}` : null);

let query = ""; // the words that the list is about: while one types on, a letter or two behind the field
/** The row that enter opens before one was chosen: the first result. On the start page and in a filter there is none. */
const untouched = () => (found?.q || found?.people.length ? 0 : -1);
function run({ keep = false, text } = {}) {
  if (text == null) { // of what stands in the field now
    clearTimeout(timer); clearTimeout(pause); timer = pause = 0;
    if (!loading) takeTyped();
    text = input.value.trim();
  }
  if (text !== query) leftAt.clear();
  if (text !== query || !text) front = openId; // a click on a text opens another chat in Messages: the row stays as it is until you type
  asking = null; query = text;
  clearTimeout(late); late = 0;
  const before = keep && touched ? keyOf(rows[selected]) : null;
  if (!keep) { touched = false; shown = 0; listed = false; }
  found = lit = reason = null;
  if (active() && !loading) {
    // One letter finds people and no texts yet. When nobody has it, the start page stays, and so does the list of a filter or of a person.
    const letter = isLetter(text);
    found = letter && tab === "all" && !tokens.length ? called(index, text) : collect(index, letter ? "" : text, filter(), chosenTime(text));
    if (found?.q) {
      daysFirst(found, text);
      if (spots().length) found.people = []; else broad = { key: broadKey(text), found: { ...found } }; // you look in one chat: no other people belong there
      if (spots().length && text === pickedFor) { // what brought this chat into the row stands in its list too, also when the search in this chat alone finds nothing near enough
        const all = everywhere(text), names = new Set(spots().map((t) => t.v));
        for (const t of ["messages", ...TABS.slice(1)]) { const there = new Set(found[t].map(keyOf)); found[t] = [...found[t], ...all[t].filter((r) => !r.none && names.has(r.doc.chat) && !there.has(keyOf(r)))]; }
      }
      const said = saying(found), own = TABS.some((t) => found[t === "all" ? "messages" : t].some((r) => !r.far && !r.lacks)), all = spots().length && text !== pickedFor && found.q.terms.length && !said.length && !own ? saying(everywhere(text)) : []; // one that you picked for these words has something for them
      if (all.length) Object.assign(found, { messages: all, elsewhere: within(), people: [], links: [], photos: [], files: [], places: [], leads: [] }); // this chat does not have it: say so, and show who has
      else if (said.length && found.q.terms.length) { const there = new Set(withWords().map((c) => c.name)); if (!found.missing.length && found.people.every((n) => index.groups.has(n) && there.has(n))) found.people = []; } // "dinner": the row under the filters has the Dinner club, when somebody said it there
      lit = finder(found.highlight);
      reason = finder(found.words);
      waitFor(askRelated(wordsOf(found.q)));
      waitFor(askMeaning(found.q));
    }
  }
  rows = layout();
  // The chosen text stays chosen. When newer ones push it out of the first five, all are shown; when it is gone, nothing is chosen, and enter opens nothing.
  const at = before && found ? found[kind].findIndex((r) => keyOf(r) === before) : -1;
  if (at >= cut()) { shown = Math.max(60, at + 1); rows = layout(); }
  selected = before ? rows.findIndex((r) => keyOf(r) === before) : untouched();
  draw(keep);
}

/** A new search. It asks for the related words and the meaning first, and then the list is drawn once. Until then the old one stays, for 90 ms at most.
 *  Letters that come in between have a search of their own: drawn without its answer, the list would change twice. */
let asking = null, slow = false; // slow: the last time that a word in very many texts was searched, this Mac needed so long that the next letters had to wait
async function search(whole = false) {
  clearTimeout(timer); clearTimeout(pause); timer = pause = 0;
  let text = input.value.trim();
  const last = text.search(/\s\S+$/);
  const heavy = last > 0 && index.places(wordsIn(text).at(-1) ?? "") > index.size / 8; // "when is th"
  if (!whole && last > 0 && (isLetter(text.slice(last)) || (heavy && slow))) { // "when is m": one letter of another word finds half of all texts, and takes long. It waits for the next letter, or for a pause
    pause = setTimeout(search, 250, true);
    text = text.slice(0, last).trim();
  }
  if (!whole && text === query && found && !FILTER.test(text)) { asking = null; return; } // a space behind the word, or a letter that went again: these words stand there already. What is on its way for others does not come any more
  if (!whole && asking?.text === text) return; // they are on their way already
  const mine = asking = { text };
  if (!text || FILTER.test(text) || loading) return run();
  if (isLetter(text)) return run({ text });
  const q = understood(index, text, filter(), chosenTime(text)), jobs = [askMeaning(q), askRelated(wordsOf(q)).then(() => askMeaning(q))]; // twice: a word that nobody wrote is known only by its related words
  jobs.forEach(waitFor);
  await Promise.race([Promise.all(jobs), sleep(window.__patience ?? 90)]); // a test on a busy Mac waits longer
  if (asking !== mine) return; // a newer search or a key was faster
  const start = performance.now();
  run({ text });
  if (heavy) slow = performance.now() - start > 150;
}

// What comes later (a slow answer, a new text) puts the rows in a new order, and the chats above them. Not under the pointer, though:
// while the mouse is down, or was just moved over them, that waits. And Enter waits for it, or it would open a row that is about to move.
let late = 0, down = false, movedAt = -Infinity;
const open = new Set(), sleep = (ms) => new Promise((done) => setTimeout(done, ms));
const waitFor = (job) => { open.add(job); job.finally(() => open.delete(job)); };
function rerun() {
  clearTimeout(late); late = 0;
  if (timer || asking || pause) return; // a search is on its way and draws it
  if (down || menu || performance.now() - movedAt < 500 || emptied()) late = setTimeout(rerun, 100); else run({ keep: true });
}
document.addEventListener("mousedown", (e) => { down = !e.button && !e.ctrlKey; }, true); // after a menu no mouseup comes
for (const type of ["mouseup", "dragend", "blur"]) addEventListener(type, (e) => { if (type !== "blur" || e.target === window) setTimeout(() => { down = false; }); }, true); // the click comes right after the mouseup

// What lies under the pointer has the class "over", and no rule says :hover. WebKit follows the pointer only while iFind has the keyboard, and that goes back to
// Messages with every click on a text. So the app says where the pointer is (Pointer in mac/main.swift). With no place it left, or another window lies there.
let pointer = null, over = [], rest = 0;
window.__point = (x, y) => {
  pointer = x == null ? null : [x, y];
  if (y >= (where.hidden ? list : where).offsetTop) movedAt = performance.now(); else if (emptied()) run();
  feel();
};
/** Also after the list under a still pointer has changed or was scrolled. */
function feel() {
  const now = [];
  for (let el = pointer && document.elementFromPoint(...pointer); el; el = el.parentElement) if (el.matches("button, .head, [data-i]")) now.push(el);
  for (const el of over) if (!now.includes(el)) el.classList.remove("over");
  for (const el of now) el.classList.add("over");
  over = now;
}
document.addEventListener("visibilitychange", () => { if (document.hidden) window.__point(); }); // it went away under the pointer, and comes back somewhere else

/** Does this with the row that is first once everything is in, at most 0.3 s later. With a row chosen by hand, at once. */
let entering = false;
async function settled(then) {
  if (entering) return;
  if (!touched && open.size) {
    const text = input.value;
    entering = true;
    const end = performance.now() + 300;
    while (open.size && performance.now() < end) await Promise.race([...open, sleep(end - performance.now())]);
    entering = false;
    if (input.value !== text) return; // typed on
  }
  if (late && !touched) run({ keep: true });
  then();
}

/** Is there a text with one of the words? If not, what is there only means something like them. */
const says = (terms, all) => all.messages.some((m) => m.doc.words.some((w) => terms.some((t) => w.startsWith(t) || stem(w) === stem(t))));
/** What the list shows: the last searches, or the hits. When the words are in no text, but in a photo, a file or a link, that. */
let kind = "messages";
/** A word, and then a person: you look through all mentions with them. So this list is whole: no "Show More", and it grows while you scroll. */
const whole = () => !!found?.q && !found.elsewhere && tokens.some((t) => t.exact);
const SCREENFUL = 24; // cards that are drawn first
/** How many rows of this kind are drawn. */
const cut = () => (kind === "messages" && shown === FEW ? few(found.messages, query) : shown);
function layout() {
  if (!found) return [...(loading ? [] : close.slice(0, inRow()).map((p) => ({ kind: "friend", ...p }))), ...(recent.length || loading ? recent.slice(0, 5).map((r) => ({ kind: "recent", text: sayRecent(r), again: r })) : tries().map((text) => ({ kind: "recent", text, again: { text }, first: true })))];
  const was = kind;
  kind = tab !== "all" ? tab : (!(spots().length && found.messages.length) && justCards(found)) || "messages"; // in a chosen chat its texts stay: one of them brought it into the row
  if (kind !== was) shown = 0; // so many cards are not so many texts: a new text can turn one list into the other
  shown ||= kind !== "messages" ? SCREENFUL : whole() ? 60 : FEW;
  return [...(kind !== "messages" ? [] : listed ? everyone() : folks().slice(0, inRow())), ...above().flatMap(few4), ...found[kind].slice(0, cut()), ...(short() ? things().filter((type) => !above().includes(type)).flatMap(few4) : [])];
}
/** Do the photos, links and documents stand below the texts? Not when the list goes on. */
const short = () => kind === "messages" && (shown === FEW || (whole() && found.messages.length <= shown));
/** The kinds that stand above the texts, see leads in lists.js. */
const above = () => (short() && found ? (found.leads ?? []).filter((type) => found[type].length) : []);
const few4 = (type) => found[type].filter((r) => !r.far).slice(0, type === "photos" ? 4 : 2);
/** The words stand only in a photo, say: then photos get the whole page. Not when another kind has them too ("seat" is in a photo and in a ticket), and not when a text has what was asked for: "maya address". */
function justCards(all) {
  const terms = all.q?.terms ?? [];
  return !all.people.length && (!all.messages.length || (terms.length > 0 && terms.every((t) => index.knows(t)) && !says(terms, all) && !all.messages.some((m) => m.doc.kinds & all.q.kinds))) && onlyKind(all);
}
function onlyKind(found) {
  const seen = new Set(), key = (r) => r.url ?? r.file?.key ?? r.address; // a link to a map is a link and a place
  const all = ["links", "photos", "files", "places"].filter((t) => found[t].filter((r) => !r.far && !seen.has(key(r)) && seen.add(key(r))).length);
  return all.length === 1 && all[0];
}
/** Below the first five texts, as Messages does: two links, four photos, two documents and two places, the best first, or of one person or group the newest. Not for a date alone. */
function things() {
  const q = found.q, ask = q ? q.terms.length || q.people.length || !q.range : tokens.some((t) => t.k !== "date");
  return ask ? TABS.slice(1) : [];
}

const FACES = 4; // people before "Show More", as in Messages
let listed = false; // all people as a list, not four of them as faces
/** The last text with a person or in a group. Someone without a chat of their own has one in a group. */
const lastOf = (r) => index.chats.get(r.id ?? chatOf.get(r.name))?.at(-1) ?? lastBy.get(r.name);
const lastUsedFirst = (list) => list.map((r) => [r, lastOf(r)?.t ?? 0]).sort((a, b) => b[1] - a[1]).map(([r]) => r);
/** The people with the typed name, and as a list also every group with the name in its title, or after more than one letter with one of them in it. */
const idOf = (r) => r.id ?? chatOf.get(r.name) ?? lastOf(r)?.from;
const isGroup = (r) => !!index.chats.get(chatOf.get(r.name))?.[0].group;
/** The faces: first a person, then a group. Who is called just as it was typed stands before the longer names: "alex" is Alex, and then Alexandra, also when she wrote last. */
function folks() {
  const all = lastUsedFirst(found.people.map((name) => ({ kind: "person", name }))), last = wordsIn(query).at(-1), rank = (r) => (isGroup(r) ? 2 : wordsIn(r.name).includes(last) ? 0 : 1);
  return all.sort((a, b) => rank(a) - rank(b));
}
function everyone() {
  const words = wordsIn(query), titled = (title) => { const parts = wordsIn(title); return words.length > 0 && words.every((w) => parts.some((p) => p.startsWith(w))); };
  const people = folks().filter((r) => !isGroup(r)), names = new Set(people.map((r) => r.name));
  const groups = [...index.chats].filter(([id, l]) => l[0].group && (titled(l[0].chat) || (found.q && members[id]?.some((n) => names.has(n))))).map(([id, l]) => ({ kind: "group", id, name: l[0].chat }));
  return lastUsedFirst([...people, ...groups]);
}

// On-device related words (Apple word embeddings, served by the app). Search again once they arrive.
const wordsOf = (q) => [...q.terms, ...(q.said ?? []), ...(q.glued ?? [])]; // also a word that is read as a name: when the list knows it, it is an ordinary word
async function askRelated(terms) {
  const all = terms.filter((t) => t.length >= 3 && !STOP.has(t) && !/\d/.test(t)), want = all.filter((t) => !relatedAsked.has(t));
  if (want.length) { const answer = fetchRelated(want); want.forEach((t) => relatedAsked.set(t, answer)); }
  await Promise.all(all.map((t) => relatedAsked.get(t)));
}
async function fetchRelated(want) {
  try {
    const data = await (await fetch(`ifind://app/api/related?w=${encodeURIComponent(want.join(","))}`)).json();
    for (const [term, words] of Object.entries(data)) index.setRelated(term, words);
    if (found?.q && want.some((t) => wordsOf(found.q).includes(t))) { waitFor(askMeaning(found.q)); rerun(); }
  } catch { /* related words are a bonus */ }
}

/** The texts that mean nearly the same, also when they share no word with the question (mac/Meaning.swift). */
function askMeaning(q, again = false) {
  const about = q.about, wide = q.people.length || q.range || tokens.length; // with a person or a time it takes more, to have enough of theirs
  const key = wide ? 5000 : 200;
  if (!about || !q.terms.some((t) => index.knows(index.meant(t)))) return Promise.resolve();
  const asked = askedFor.get(about);
  if (!again && index.meaning.has(about) && asked?.key >= key) return asked.job; // when the answer is still on its way, whoever asks again waits for the same one: without it the list would change twice
  if (!again && !index.meaning.has(about)) index.setMeaning(about, []);
  const job = fetchMeaning(about, key, q.terms);
  askedFor.set(about, { key, job });
  return job;
}
async function fetchMeaning(about, key, terms) {
  const right = () => about.split(" ").map((w) => index.meant(w)).join(" "); // the word that was meant: "library" for "libary"
  if (right() !== about) await askRelated(terms); // unless Apple's list knows it: "vegan" is not Vegas
  try {
    // A rare word that nobody here wrote can also be typed right. So the model gets both forms, and each text the better one of its two scores.
    const all = new Map();
    for (const text of new Set([about, right()])) for (const [id, much] of await (await fetch(`ifind://app/api/meaning?n=${key}&q=${encodeURIComponent(text)}`)).json()) if (!(all.get(id) >= much)) all.set(id, much);
    index.setMeaning(about, [...all].sort((x, y) => y[1] - x[1]));
    if (found?.q?.about === about) rerun();
  } catch { askedFor.delete(about); }
}
const askedFor = new Map(); // what was asked, for how many texts, and the answer or the wait for it

// ---------- words and pictures ----------

const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const first = (name) => firstNames[name] ?? name; // someone who is not in Contacts keeps the whole number
// Photos live in one style sheet, so the rows a keystroke redraws only name a class and never load a picture again.
let faces = {}, members = {}, facesStamp = "", firstNames = {}, namesStamp = ""; // members: the names of the people in a group
async function loadFaces(stamp) {
  facesStamp = stamp;
  try {
    const got = await (await fetch("ifind://app/api/faces")).json();
    faces = got.chats;
    index.members = members = got.members ?? {};
    $("#faces").textContent = got.images.map((url, i) => `.avatar .f${i}{background-image:url(${url})}`).join("\n");
  } catch { /* everyone gets the plain figure */ }
}
// A slot is a photo number, initials, "" for someone not in Contacts, or 🏢 for a company.
const slot = (s) => (typeof s === "number" ? `<i class="f${s}"></i>` : s === "🏢" ? `<i class="company"></i>` : s ? `<i class="${[...s].length > 1 ? "" : "one"}">${esc(s)}</i>` : `<i class="nobody"></i>`);
const chatOf = new Map(), lastBy = new Map(); // name -> the 1:1 chat with that person, or the group; and name -> the last text of that person
const avatarOf = (chatId, name = "") => {
  const own = [name.split(/\s+/).filter((w) => /^\p{L}/u.test(w)).map((w) => w[0]).slice(0, 2).join("").toUpperCase()];
  const slots = faces[chatId]?.length ? faces[chatId] : own;
  return `<div class="pic avatar${slots.length > 1 ? ` group n${slots.length}` : ""}" aria-hidden="true">${slots.map(slot).join("")}</div>`;
};

/** Who wrote a text. In a group by their own id: two people can have one name, and some have no chat of their own. */
const faceOf = (d) => (d.group ? avatarOf(d.from ?? chatOf.get(d.sender), d.sender) : avatarOf(d.chatId, d.chat));

// A date in the user's own format, from the system (window.__formats, see mac/Look.swift).
function formatted(d, kind) {
  const f = window.__formats, h = d.getHours(), two = (n) => String(n).padStart(2, "0");
  const part = { y: d.getFullYear(), yy: two(d.getFullYear() % 100), M: d.getMonth() + 1, d: d.getDate(), H: h, h: h % 12 || 12, m: d.getMinutes(), a: h < 12 ? f.am : f.pm };
  return f[kind].replace(/'([^']*)'|(yy|[yMdHhma])\2*/g, (all, quoted, k) => quoted ?? (k === "y" || k === "yy" ? (all.length === 2 ? part.yy : part.y) : all.length > 1 ? two(part[k]) : part[k]));
}

// Kept, because making one of these takes longer than drawing a row.
const weekday = new Intl.DateTimeFormat("en-US", { weekday: "long" });
const daysAgo = (t) => Math.max(0, Math.round((new Date().setHours(0, 0, 0, 0) - new Date(t).setHours(0, 0, 0, 0)) / 86400000));

// As in the Messages list: the time today, Yesterday, the weekday for a week, then the date.
function when(t) {
  const d = new Date(t), days = daysAgo(t);
  return days === 0 ? formatted(d, "time") : days === 1 ? "Yesterday" : days < 7 ? weekday.format(d) : formatted(d, "date");
}

const shortDate = (t) => (daysAgo(t) < 7 ? when(t) : new Intl.DateTimeFormat("en-US", new Date(t).getFullYear() === new Date().getFullYear() ? { month: "short", day: "numeric" } : { month: "short", day: "numeric", year: "numeric" }).format(t));

/** "October 2026", "Oct 17", "Dec 1 – 12", "since Dec 1". b is the first moment after it. */
function rangeLabel(a, b) {
  const now = new Date(), f = (t, o) => new Intl.DateTimeFormat("en-US", o).format(t);
  const day = (t) => f(t, { month: "short", day: "numeric", ...(new Date(t).getFullYear() === now.getFullYear() ? {} : { year: "numeric" }) });
  if (a == null || a === -Infinity) return `before ${day(b)}`;
  if (b == null || b > Date.now() - 60000) return daysAgo(a) === 0 ? "Today" : `since ${day(a)}`;
  const s = new Date(a), last = new Date(b - 1), e = new Date(b);
  if (s.toDateString() === last.toDateString()) return daysAgo(a) === 1 ? "Yesterday" : day(a);
  if (s.getDate() === 1 && e.getDate() === 1 && !(b % 60000)) {
    if (s.getMonth() === last.getMonth() && s.getFullYear() === last.getFullYear()) return f(a, { month: "long", year: "numeric" });
    if (s.getMonth() === 0 && last.getMonth() === 11 && s.getFullYear() === last.getFullYear()) return String(s.getFullYear());
    return `${f(a, { month: "short" })} – ${f(last, { month: "short", year: "numeric" })}`;
  }
  return `${day(a)} – ${s.getMonth() === last.getMonth() ? last.getDate() : day(last)}`;
}

/** Finds words in a text. 7pm is also "7 pm", and 1850 "1,850" (tokens). Of a typed word only the typed letters count, as in Messages: at the beginning of a word, and from four letters on also inside one. Any other word is there as a whole. */
function finder(words) {
  const { terms, said = [], letters = [] } = found.q, typed = new Set([...terms, ...said, ...letters]);
  // The typed letters first, and no word that only goes on after them: "7" stood behind a hundred numbers that begin with it, and was cut off.
  const some = [...new Set([...letters, ...words])].filter((w) => !/^[a-z]$/.test(w) && !letters.some((l) => w !== l && w.startsWith(l))).slice(0, 40).sort((a, b) => b.length - a.length);
  const signed = letters.filter((w) => /^\p{L}{2,}$/u.test(w)).map((w) => `(?<![\\p{L}\\p{N}])${[...w].join("[-.]?")}(?![\\p{L}\\p{N}])`); // the whole word with a sign in it: "wifi" is wi-fi
  return some.length ? new RegExp([...some.map((w) => /^[\p{sc=Han}\p{sc=Hiragana}\p{sc=Katakana}\p{ExtPict}]/u.test(w) ? w
    : `${typed.has(w) && w.length > 3 ? "" : "(?<![\\p{L}\\p{N}])"}${/^\d+[ap]m$/.test(w) ? w.replace(/(?=[ap]m$)/, "(?::00)? ?") : /^\d{4,}$/.test(w) ? w.replace(/\B(?=(\d{3})+$)/g, ",?") : w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&").replace(/'/g, "['\u2019]").replace(/^(\p{L}+?)(s|re|m|ll|ve|d|t)$/u, "$1['\u2019]?$2")}${typed.has(w) ? "" : "(?![\\p{L}\\p{N}])"}`), ...signed].join("|"), "giu") : null;
}
// Lights search words in text nodes only, never inside tags or links.
function markHTML(html) {
  if (lit) {
    const rx = lit, mark = (s) => {
      const plain = fold(s);
      if (plain.length !== s.length) return s.replace(rx, "<mark>$&</mark>");
      let out = "", at = 0;
      for (const m of plain.matchAll(rx)) { out += s.slice(at, m.index) + `<mark>${s.slice(m.index, m.index + m[0].length)}</mark>`; at = m.index + m[0].length; }
      return out + s.slice(at);
    };
    let inLink = false;
    html = html.replace(/(<[^>]+>)|([^<]+)/g, (m, tag, txt) => {
      if (tag) { if (/^<a\b/.test(tag)) inLink = true; else if (tag === "</a>") inLink = false; return tag; }
      // Skip HTML entities (&amp; &quot; …) so a search for "amp" never splits one.
      return inLink ? txt : txt.replace(/(&[#\w]+;)|([^&]+)/g, (m2, ent, plain) => ent ?? mark(plain));
    });
  }
  return html;
}

const marked = (text) => markHTML(esc(text));
/** The part of a long text where most of the typed words are, or else the words that mean nearly the same. lead: with this much of what stands before them, and it ends after a whole word, but a long link may be cut.
 *  The lines stay as they were written, without the empty ones. Only a bubble shows them (mac.css). */
function excerpt(text, max, lead = 0) {
  text = text.replace(/\s*\n\s*/g, "\n").replace(/[^\S\n]+/g, " ").trim();
  if (text.length <= max) return text;
  const low = fold(text.toLowerCase()), at = [];
  for (const rx of [lit, reason]) if (rx && !at.length) at.push(...[...low.matchAll(rx)].slice(0, 99));
  let best = 0, most = 0;
  for (const { index: i } of at) { const n = new Set(at.filter((m) => m.index >= i && m.index < i + max - 12).map((m) => m[0])).size; if (n > most) { most = n; best = i; } }
  let start = Math.max(0, lead ? Math.min(best - lead, text.length - max) : best - Math.min(24, max >> 4));
  if (start) start += Math.max(0, text.slice(start - 1).search(/\s/));
  const part = text.slice(start, start + max), more = start + max < text.length;
  return (start ? "…" : "") + (lead && more ? part.replace(/\s+\S{0,30}$/, "").replace(/[\s,.;:]+$/, "") : part) + (more ? "…" : "");
}
const has = (text) => !!text && !!reason && fold(text).search(reason) >= 0;

/** A picture of a file, made by the app, `px` points at its long side. It is asked for when its card comes near (watch). */
const picture = (id, px) => `<img data-file="${id}?side=${px}" alt="">`;
/** The middle of a photo. 240 points are enough for each width of the panel, and the small copy that a phone puts into its photos has them: that one is read in 3 ms, the whole photo in 80. */
const photo = (id) => `<img data-file="${id}?side=240&square=1" alt="">`;
// Only the pictures on the screen and one screen around it are asked for, the nearest first. Nobody waits for the thousand photos that they scrolled past: what has gone by is called off.
// A picture that comes for the first time fades in. One that was here before stands there at once, or a list would blink with every letter.
const seen = new Set();
const near = new IntersectionObserver((cards) => {
  const far = ({ boundingClientRect: r, rootBounds: all }) => Math.abs(r.top + r.bottom - all.top - all.bottom);
  for (const { target } of cards.filter((c) => c.isIntersecting).sort((x, y) => far(x) - far(y))) ask(target);
  for (const { target, isIntersecting } of cards) if (!isIntersecting) for (const img of target.querySelectorAll("img.new")) { img.removeAttribute("src"); img.classList.remove("new"); }
}, { root: list, rootMargin: "100% 0px" });
function ask(card) {
  const img = card.querySelector("img[data-file]:not([src])");
  if (!img) return;
  img.classList.toggle("new", !seen.has(img.dataset.file));
  img.src = `ifind://app/file/${img.dataset.file}`;
}
/** New cards are in the list, from this one on. Those that one sees now do not wait for the observer, which comes a moment later. */
function watch(from = 0) {
  for (const img of list.querySelectorAll("img.new")) if (img.complete) { if (img.naturalWidth) img.classList.remove("new"); else img.removeAttribute("src"); } // it came, or did not, while another list stood here
  const box = list.getBoundingClientRect(), cards = [...list.querySelectorAll(".card")].slice(from), places = cards.map((card) => card.getBoundingClientRect());
  cards.forEach((card, i) => { if (places[i].top < box.bottom && places[i].bottom > box.top) ask(card); near.observe(card); });
}
list.addEventListener("load", ({ target: img }) => { if (img.dataset.file) { seen.add(img.dataset.file); img.classList.remove("new"); } }, true); // it does not bubble
/** The file is not on this Mac: iCloud has it, and Messages gets it when one looks at it there. */
list.addEventListener("error", ({ target: img }) => {
  const box = img.closest(".preview");
  img.remove();
  if (img.matches(".app")) return;
  box?.closest(".card").classList.remove("pictured"); // a link shows its compass, an app its icon
  if (box?.matches(".photo, .page")) box.classList.add("away");
}, true); // the policy of the app allows no script in an attribute, and an error does not bubble
/** The length of each film, as Messages shows it. The app reads it in the file, once. null: it was asked for, "": the file does not say it. */
const lengths = new Map();
const clock = (seconds) => { const s = Math.round(seconds), h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, two = (n) => String(n).padStart(2, "0"); return `${h ? `${h}:${two(m)}` : m}:${two(s % 60)}`; };
async function filmLengths() {
  const want = [];
  for (const el of list.querySelectorAll(".film:not([data-length])")) {
    const { id } = rows[el.closest("[data-i]").dataset.i].file, length = lengths.get(id);
    if (length != null) el.dataset.length = length; else if (length === undefined && want.length < 100) want.push(id);
  }
  if (!want.length) return;
  for (const id of want) lengths.set(id, null);
  let got = {};
  try { got = await (await fetch(`ifind://app/api/lengths?ids=${want.join()}`)).json(); } catch { /* it is a film also without its length */ }
  for (const id of want) lengths.set(id, got[id] ? clock(got[id]) : "");
  filmLengths();
}
const host = (url) => { try { return new URL(/^https?:/i.test(url) ? url : `https://${url}`).hostname.replace(/^www\./, ""); } catch { return url; } };
// The page itself says its title and the name of its site, so the real address always stands beside them, on a line of its own.
const linkTitle = (it) => it.inside?.title || own(it.doc.text).replace(/[\s:,\u2013\u2014-]+$/, "") || host(it.url); // "here is the link:"
const LINK = /https?:\/\/[!-~]+|\bwww\.[!-~]+/gi; // Chinese words right behind it are not a part of it
const own = (text) => text.replace(LINK, "").trim();
const who = (d) => (d.me ? "You" : first(d.sender));
const whereabouts = (d) => (d.group ? `${who(d)} in ${d.chat}` : d.me ? `You to ${first(d.chat)}` : first(d.sender));

const time = (t, clock) => `<time>${esc(clock ? formatted(new Date(t), "time") : shortDate(t))}</time>`;
// The box means: this one is open in Messages, or an arrow key went there. So the first result has none after a search, and enter opens it all the same.
const boxed = (i) => touched && i === selected, option = (i) => `id="r${i}" role="option" aria-selected="${i === selected}" data-i="${i}"`, chosen = (i) => (boxed(i) ? " sel" : "");
const recentHTML = (r, i) => `<div class="row${chosen(i)}" ${option(i)}><i class="glyph"></i><div class="who">${esc(r.text)}</div>${r.first ? "" : `<button class="drop" data-act="drop" tabindex="-1" title="Remove" aria-label="${esc(`Remove ${r.text} from recent searches`)}"></button>`}</div>`;

/** A name, with the letters lit that were typed. */
function typedIn(name) {
  const words = wordsIn(query);
  return name.split(" ").map((part) => { const n = words.find((w) => fold(part.toLowerCase()).startsWith(w))?.length ?? 0; return (n ? `<mark>${esc(part.slice(0, n))}</mark>` : "") + esc(part.slice(n)); }).join(" ");
}
const personHTML = (r, i) => `<div class="person${chosen(i)}" ${option(i)}>${avatarOf(idOf(r), r.name)}${nameTag(r.name, typedIn(r.name))}</div>`;
/** One of all people and groups, as a chat stands in the list of Messages. Small below: the last text, and for a group who of that name is in it. */
function mateHTML(r, i) {
  const last = lastOf(r), names = new Set(found.people), here = members[r.id] ?? [], ours = here.filter((n) => names.has(n));
  const small = r.kind === "group" ? (ours.length ? ours : here).map(typedIn).join(", ") : last ? esc(`${last.me ? "You: " : last.group ? `In ${last.chat}: ` : ""}${said(last).slice(0, 200)}`) : "";
  return `<div class="mate${chosen(i)}" ${option(i)}>${avatarOf(idOf(r), r.name)}<b>${typedIn(r.name)}</b>${last ? time(last.t) : "<time></time>"}<span>${small}</span></div>`;
}
/** Who, and in which group. A search for "ski trip" also finds what stands in the group with that name, so its name is lit too. */
const byline = (d) => (!d.me ? `<b>${esc(d.sender)}</b>${d.group ? `<span><em>${typedIn(d.chat)}</em></span>` : ""}` : `<span class="to">to ${d.group ? typedIn(d.chat) : esc(first(d.chat))}</span>`); // Messages does not say to whom
const quoted = (words) => [...new Set(words)].map((w) => `“${w}”`);
/** The first group has what was typed. What is only close: apart from each other, as the beginning of a word, or in another form. */
const isTyped = (r) => !!r?.reasons?.includes("typed") && r.group === found.first;
/** Is it from the time that was typed? */
const inDays = (r, all = found) => r.doc.t >= all.q.range.start && r.doc.t < all.q.range.end;
let from = -1, other = -1, none = false; // the rows where "Similar" and "Other days" begin; none: no text at all is from the time that was typed
/** One day was asked for. Then the rows say the time: the day stands above them. */
const oneDay = () => !!found?.q?.range && found.q.range.end - found.q.range.start < 90000000;
/** The title says the days only as long as the texts below it are from them. */
function headings() {
  const start = rows.findIndex((r) => r.kind === "messages");
  [from, other, none] = [relatedAt(), -1, false];
  if (start < 0 || !found.q?.range) return;
  let i = start;
  while (rows[i]?.kind === "messages" && inDays(rows[i])) i++;
  if (i === start) none = true;
  else if (rows[i]?.kind === "messages") { other = i; if (from > i) from = -1; } // one title is enough for what is not from these days
}
/** After the first group that has a text: what has all the typed words in the same way. When none has them all, "Similar" is the first heading already. */
function relatedAt() {
  let i = rows.findIndex((r) => r.kind === "messages");
  if (!isTyped(rows[i])) return -1;
  while (isTyped(rows[i])) i++;
  return rows[i]?.kind === "messages" ? i : -1;
}
/** The heading of what does not say exactly what was typed. */
const similar = () => "<b>Similar</b>";
/** Of a text that is only a link the bubble shows the title of its page. A sign says so, or it looks as if that person wrote these words. */
const onlyLink = (d, says) => (own(d.text) || d.files.length || !urlsIn(d.text).length || /^(https?:|www\.)/i.test(says) ? "" : parts(d).some(TYPES.places.is) ? " place" : " link");
/** A text, as the search of Messages shows it: a bubble, mine on the right, theirs on the left with the face and the name. */
function bubbleHTML(r, i, at = i) { // Ask has numbers of its own
  const d = r.doc, line = Math.floor((bubbleRoom() - 24) / 6.4), says = shortLinks(said(d), Math.min(30, line - 6)); // line: the letters in one
  const face = d.me ? "" : faceOf(d);
  return `${at === other || at === from ? `<div class="kind">${at === other ? "<b>Other days</b>" : similar()}</div>` : ""}<div class="hit${from >= 0 && at >= from ? " also" : ""}${d.me ? " mine" : ""}${d.green ? " green" : ""}${chosen(at)}" ${option(at)}><div class="line">${byline(d)}${time(d.t, oneDay() && inDays(r))}</div>${face}<div class="bubble${onlyLink(d, says)}"><p>${marked(excerpt(says, line * 4 + 12, line))}</p></div></div>`;
}
/** Links as their site and the start of their path, on one line: the rest says nothing, and pushed out what somebody wrote. The site is never cut, so one sees where a link goes.
 *  One stays whole when nothing but its rest has the typed word. */
function shortLinks(text, room) {
  const cut = (keep) => text.replace(LINK, (url) => {
    const bare = url.replace(/^(https?:\/\/)?(www\.)?/i, "").replace(/\/$/, ""), site = bare.match(/^[^/?#]*/)[0], way = bare.slice(site.length).match(/^[^?#]*/)[0];
    const start = site + way.slice(0, Math.max(0, room - site.length)), short = bare.length < room + 3 ? bare : `${start}…`; // not for one letter or two
    return keep && has(url) && !has(short) ? url : short;
  });
  const short = cut(false);
  return has(text) && !has(short) ? cut(true) : short;
}
/** What a text says, with the title of its page and the names of its files where they tell more. */
function said(d) {
  const page = Object.values(d.inside ?? {}).find((x) => x.kind === "link")?.title; // a bare address says nothing, its page does
  const photos = d.files.filter(isPhoto).length, files = [photos > 1 ? `${photos} photos` : photos ? "Photo" : "", ...d.files.filter((f) => !isPhoto(f)).map((f) => f.name)].filter(Boolean).join(", ");
  const text = (page ? [own(d.text), page].filter(Boolean).join(" · ") : d.text) || files || "Attachment";
  return d.text && files && found?.q?.terms.length && !has(text) ? `${text} · ${files}` : text; // "for the visa" is there for its insurance.pdf: say so
}
/** The widest a bubble gets: as in Messages nine tenths of its column, and all of it in a narrow window. */
const bubbleRoom = () => { const side = parseFloat(getComputedStyle(list).paddingLeft), column = innerWidth - 2 * side - (list.classList.contains("one") ? 28.5 : 63.5); return Math.min(column, Math.max(160, column * 0.9)); };
/** Nothing is from the time that was typed: the texts below are from other days. */
function noneHTML() {
  const { range, terms } = found.q, label = rangeLabel(range.start, range.end), what = terms.join(" ").replace(/(?<=\p{sc=Han}) (?=\p{sc=Han})/gu, "");
  return `<div class="note">${esc(`No text ${/^(since|before) /.test(label) ? "" : "from "}${/^(Today|Yesterday)$/.test(label) ? label.toLowerCase() : label}${what ? ` says “${what}”` : ""}.`)}</div>`;
}
/** The days that "last week" stands for. */
const days = () => (found.q?.range && !none ? `<small>${esc(rangeLabel(found.q.range.start, found.q.range.end))}</small>` : "");
function messagesHTML() {
  headings();
  const people = rows.filter((r) => !r.doc), all = found.messages.length, more = shown <= FEW;
  // Not even the text at the top has all the typed words: then all of them are only similar, and the heading says so. Who asks for a time asks for texts that do not say it.
  const top = rows.find((r) => r.kind === "messages"), q = found.q, near = q?.terms.length > 0 && !q.range && !!top && !isTyped(top);
  const many = headed(), count = many > FEW && !near && !none ? `<small>${many.toLocaleString()}</small>` : ""; // how many texts of the first group, in all chats or in the chosen one, when there are more than one sees
  const button = (act, more) => `<button data-act="${act}" tabindex="-1">Show ${more ? "More" : "Less"}</button>`;
  const cards = (type) => {
    const some = rows.map((r, i) => (r.kind === type ? cardHTML(r, i, true) : "")).join("");
    return some && `<div class="kind"><b>${TITLES[type]}</b>${found[type].length > rows.filter((r) => r.kind === type).length ? `<button data-tab="${type}" tabindex="-1">Show More</button>` : ""}</div><div class="grid ${type}">${some}</div>`;
  }, lead = above();
  return `<div class="talk" data-width="${innerWidth}">${people.length ? `<div class="kind"><b>Conversations</b>${listed || everyone().length > people.length ? button("people", !listed) : ""}</div>${listed ? `<div class="mates">${people.map(mateHTML).join("")}</div>` : `<div class="faces" style="--columns:${inRow()}">${people.map(personHTML).join("")}</div>`}` : ""}${lead.map(cards).join("")}${all ? `<div class="kind">${near && !found.elsewhere ? similar() : `<b>${found.elsewhere ? esc(`Not ${found.elsewhere}, but in other chats`) : none ? "Other days" : `${TITLES.all}${found.instead.length ? esc(` with ${quoted(found.instead).join(", ")}`) : ""}`}</b>${days() || count}`}${all > few(found.messages, query) && !whole() ? button(more ? "more" : "less", more) : ""}</div>` : ""}${inParts(rows.flatMap((r, i) => (r.kind === "messages" ? [bubbleHTML(r, i)] : [])))}${TABS.slice(1).filter((type) => !lead.includes(type)).map(cards).join("")}</div>`;
}
/** The rows beyond the first 60 stand in parts of 60. WebKit skips a part that is far from the window as a whole: else one step of the wheel took a quarter of a second in a list of 5,000. */
const inParts = (html) => html.slice(0, 60).join("") + Array.from({ length: Math.ceil(Math.max(0, html.length - 60) / 60) }, (_, k) => `<div>${html.slice(60 * (k + 1), 60 * (k + 2)).join("")}</div>`).join("");
/** Each part keeps its measured height while it is skipped, so nothing jumps. */
function restParts() {
  const parts = [...list.querySelectorAll(".talk > div:not([class])")], high = parts.map((el) => el.offsetHeight);
  parts.forEach((el, i) => { el.style.containIntrinsicSize = `auto ${high[i]}px`; el.className = "part"; });
}
const FROM_RIGHT = /^\P{L}*[\p{sc=Hebrew}\p{sc=Arabic}]/u;
/** A bubble is as wide as its longest line, and a long text ends after a whole word on its fourth line, a list or an address on its sixth: their lines are short. CSS does neither. from: the first new bubble.
 *  All bubbles are read first and then all are changed: a change between two readings lays out the whole list again, and that took seconds with 800 texts. */
function hug(from = 0, inside = list) {
  const texts = [...inside.querySelectorAll(".bubble p")].slice(from), range = document.createRange(), most = new Map(texts.map((p) => [p, p.textContent.includes("\n") ? 6 : 4]));
  for (const p of texts) p.style.width = "";
  for (let round = 0, long = texts; round < 40; round++) {
    long = long.filter((p) => p.offsetHeight > 16 * most.get(p));
    if (!long.length) break;
    for (const [p, i, j] of long.map((p) => [p, ...tooLong(p, range, round, most.get(p))])) {
      const { spot, n } = letters(p);
      range.setStart(...spot(i));
      if (j < n) range.setEnd(...spot(j)); else range.setEndAfter(p.lastChild);
      range.deleteContents();
      if (i) p.append("…"); else p.prepend("…");
      for (const c of [...p.childNodes]) if (!c.textContent) c.remove();
    }
  }
  const wide = texts.map((p) => { range.selectNodeContents(p); const lines = [...range.getClientRects()], box = p.getBoundingClientRect(); return FROM_RIGHT.test(p.textContent) ? box.right - Math.min(...lines.map((r) => r.left)) : Math.max(...lines.map((r) => r.right)) - box.left; }); // from the side where the text begins: there the sign of a link stands, and no line knows it
  texts.forEach((p, i) => { p.style.width = `${Math.ceil(wide[i] * 2) / 2}px`; });
}
/** The letters of a bubble, through its marks. */
function letters(p) {
  const nodes = [];
  let n = 0;
  for (const c of p.childNodes) { const t = c.firstChild ?? c; nodes.push([n, t]); n += t.length; }
  return { n, spot: (i) => { const [at, t] = nodes.findLast(([at]) => at <= i); return [t, i - at]; } };
}
/** What has to go from a text of too many lines, [from, to): its end, or its beginning when the end holds the found word. First whole lines, then word by word. */
function tooLong(p, range, round, most) {
  const { n, spot } = letters(p), text = p.textContent, top = p.getBoundingClientRect().top, mark = p.querySelector("mark");
  const lit = mark ? text.indexOf(mark.textContent) : -1, over = p.offsetHeight / 16 - most, whole = !round || over > 1;
  const line = (k) => { // the first letter of line k, counted from 0
    let lo = 0, hi = n;
    while (lo < hi) {
      const mid = (lo + hi) >> 1;
      let i = mid, box;
      do { range.setStart(...spot(i)); range.setEnd(range.startContainer, range.startOffset + 1); box = range.getBoundingClientRect(); } while (!box.height && ++i < hi); // a space at the end of a line has no box
      if (box.height && box.top < top + k * 16 - 2) lo = i + 1; else hi = mid;
    }
    return lo;
  };
  const word = (rx) => { const l = text.match(rx)[0].length; return l > 31 ? 9 : Math.max(1, l); }; // of a long link 8 letters
  let end = whole ? line(most) : n - word(/[\s,.;:]*[^\s…]*…?$/);
  while (end > 1 && /[\s,.;:…]/.test(text[end - 1])) end--;
  if (lit < 0 || end >= lit + mark.textContent.length) return [end, n];
  const start = whole ? line(Math.min(Math.ceil(over), Math.max(1, Math.round((mark.getBoundingClientRect().top - top) / 16) - 1))) : word(/^…?\s*[^\s…]*\s*/); // in the middle of a long list: from the line before it
  return start && start <= lit ? [0, start] : [Math.max(end, 1), n];
}
/** Where it is: the address somebody typed, the name in a sent location, or what a map link asks for. */
function placeOf(it) {
  if (it.address) return { name: it.address, more: `${who(it.doc)}, ${shortDate(it.doc.t)}` };
  if (it.file) { const name = it.file.name.replace(/\.loc\.vcf$/i, ""); return { name: /^CL$/i.test(name) ? "Current Location" : name, more: `${who(it.doc)}, ${shortDate(it.doc.t)}` }; }
  const spot = /^-?\d+\.\d+\s*,/, said = [];
  try {
    const url = new URL(it.url), p = url.searchParams;
    said.push(p.get("q"), p.get("name"), decodeURIComponent(url.pathname.match(/\/place\/([^/@]+)/)?.[1] ?? "").replace(/\+/g, " "), p.get("address"), p.get("daddr"));
  } catch { /* its page has a name */ }
  const names = [...said, it.inside?.title].filter((x) => x && !spot.test(x));
  const name = names[0] ?? "Location";
  return { name, more: names.find((x) => x.toLowerCase() !== name.toLowerCase()) ?? host(it.url) };
}
const fileSize = (bytes) => (bytes >= 1e9 ? `${(bytes / 1e9).toFixed(1)} GB` : bytes >= 1e6 ? `${(bytes / 1e6).toFixed(bytes < 1e7 ? 1 : 0)} MB` : `${Math.max(1, Math.round(bytes / 1e3))} KB`);
/** How wide a card with words is: three documents stand in a row, or two in a narrow window and below the texts, and two links or places (mac.css). */
const cardWidth = (kind, below) => { const n = kind === "files" && !below && innerWidth > 290 ? 3 : 2; return (innerWidth - 24 - 10 * (n - 1)) / n; };
/** A title with the searched word in sight, when that stands behind the letters that fit. */
const inSightOf = (text, max) => (has(text) && !has(text.slice(0, max - 2)) ? excerpt(text, max, 12) : text);
/** A link, photo, document or place, as the search of Messages shows it: a card with its picture and the face of who sent it. below: under the first texts. */
function cardHTML(r, i, below = false) {
  const d = r.doc, sel = `${isAlso(r) ? " also" : ""}${chosen(i)}`;
  const by = d.me ? avatarOf(d.chatId, d.chat) : faceOf(d), sent = `${whereabouts(d)}, ${shortDate(d.t)}`;
  const at = (name) => `${r.file ? 'draggable="true" ' : ""}${option(i)} title="${esc(name ? `${name}\n${sent}` : sent)}"`;
  if (r.kind === "photos") return `<div class="card square${sel}" ${at()} aria-label="${esc(`${/^video/.test(r.file.mime) ? "Video" : "Photo"}, ${sent}`)}"><div class="preview photo${/^video/.test(r.file.mime) ? " film" : ""}">${photo(r.file.id)}</div>${by}</div>`;
  const room = cardWidth(r.kind, below);
  if (r.kind === "files") return `<div class="card doc${sel}" ${at(r.file.name)}><div class="preview page"><div class="sheet">${picture(r.file.id, 320)}${by}</div></div><b>${r.inside?.title && has(r.inside.title) ? marked(inSightOf(r.inside.title, room / 3.2)) : fileName(r.file.name.replace(/\.\w{1,5}$/, ""), Math.floor(room / 3.2))}</b>${
    has(r.inside?.body) ? `<span class="said">${marked(excerpt(r.inside.body, Math.floor(room / 2.4), 12))}</span>` : `<span><em>${esc(shortDate(d.t))}</em>${r.file.bytes ? `<em>· ${fileSize(r.file.bytes)}</em>` : ""}</span>`}</div>`;
  const card = (name, more, inner, extra = "", sign = "") => `<div class="card${sel}${d.card ? " pictured" : ""}${extra}" ${at(name)}><div class="preview">${inner}${d.card ? picture(d.card, 480) : ""}</div>${by}<b>${marked(inSightOf(name, (room - 20) / 3))}</b><span>${sign}<em>${more}</em></span></div>`;
  if (r.kind === "places") { const { name, more } = placeOf(r); return card(name, marked(more), `<i class="big pin"></i>`, " place"); }
  const from = sharedThing(r.url);
  if (from) {
    const { app, name } = from, title = name || r.inside?.title || own(d.text) || app;
    return card(title, esc(title === app ? host(r.url) : app), `<i class="big people"></i><img class="app" src="ifind://app/icon/${encodeURIComponent(app)}" alt="">`, "", app === "Shared Album" ? `<i class="album"></i>` : "");
  }
  const title = linkTitle(r), site = host(r.url);
  return card(title, title === site ? esc(`${who(d)}, ${shortDate(d.t)}`) : marked(site), `<i class="big compass"></i>`);
}
/** The name of a file on two lines, `max` letters. Of a long one the middle goes, unless the searched word stands there: how it ends tells two versions apart. */
function fileName(name, max) {
  const half = Math.round(max * 0.6), cut = name.length > max ? `${name.slice(0, half).replace(/[\s_\-.]+[^\s_\-.]*$/, "")}…${name.slice(half + 1 - max).replace(/^[^\s_\-.]*[\s_\-.]+/, "")}` : name;
  return marked(has(name) && !has(cut) ? excerpt(name, max, 12) : cut).replace(/(<[^>]+>)|([_\-.]+)/g, (m, tag) => tag ?? `${m}<wbr>`); // it breaks after a sign, not inside a word
}
const monthName = new Intl.DateTimeFormat("en-US", { month: "long" }), monthAndYear = new Intl.DateTimeFormat("en-US", { month: "long", year: "numeric" });
let dated = false; // these cards do not say their day, no word was typed, and the list goes from the newest to the oldest
/** Only the first group of a search has what was typed (`group` in lists.js), and 3 are the ones that never have it. */
const isAlso = (r) => found?.inside && r.group !== undefined && (r.group === 3 || r.group !== found[r.kind][0].group);
/** What stands above a card in a list of its own: "Similar", where the exact ones end, and the month, where a new one begins. This month has no title: it is on top. */
function titleAbove(i) {
  const above = rows[i - 1], now = new Date(), day = new Date(rows[i].doc.t), was = above ? new Date(above.doc.t) : now, year = day.getFullYear();
  const title = isAlso(rows[i]) && !(above && isAlso(above)) ? similar() : dated && (day.getMonth() !== was.getMonth() || year !== was.getFullYear()) ? `<b>${(year === now.getFullYear() ? monthName : monthAndYear).format(day)}</b>` : "";
  return title && `<div class="kind">${title}</div>`;
}
const cardsHTML = (from = 0) => rows.slice(from).map((r, k) => titleAbove(from + k) + cardHTML(r, from + k)).join("");

/** The four people one writes with most. A text counts half after two weeks, mine count double, and a text of somebody that I opened from here counts ten.
 *  They change at most once a day, and never while one looks at them. The app keeps them for the day, so a restart shows the same ones. */
let close = [], day = {};
try { day = JSON.parse(window.__day?.[0] || "{}"); } catch { /* a damaged day is no day */ }
const keep = () => post({ kind: "recent", list: recent.map(pack), day: JSON.stringify(day) });
function closest(some = false) { // some: of the newest texts only. Then those of the day before stay, and without any it does not count for the day
  const today = new Date().toDateString(), now = Date.now(), aged = (t) => 0.5 ** ((now - t) / (14 * 86400000));
  const looking = close.length > 0 && !active() && !document.hidden;
  if ((day.date !== today || !day.ids?.length) && !looking && !(some && day.ids?.length)) { // a day with nobody does not count: before iFind may read Contacts no one has a name
    const score = new Map(), opened = (day.opened ?? []).filter(([, t]) => now - t < 14 * 86400000);
    for (const [id, chat] of index.chats) {
      if (chat[0].group || !(chat[0].chat in firstNames)) continue; // a person in Contacts, not a shop or a code
      let n = chat.length * 1e-6;
      for (let i = chat.length - 1; i >= 0 && now - chat[i].t < 90 * 86400000; i--) n += (chat[i].me ? 2 : 1) * aged(chat[i].t);
      score.set(id, n);
    }
    for (const [id, t] of opened) if (score.has(id)) score.set(id, score.get(id) + 10 * aged(t));
    day = { date: some ? "" : today, opened, first: day.first, searched: day.searched, ids: [...score].sort((a, b) => b[1] - a[1]).slice(0, FACES).map(([id]) => id) };
    if (!some) keep();
  }
  close = (day.ids ?? []).map((id) => ({ id, name: index.chats.get(id)?.[0].chat })).filter((p) => p.name);
}
/** The size of a name under a round photo, so that none is cut: 10 points, down to 9, and then it takes two lines. In a narrow window each word has its own line. */
const pen = document.createElement("canvas").getContext("2d");
const cell = (columns) => (innerWidth - 2 * parseFloat(getComputedStyle(list).paddingLeft) - 8) / columns - 5;
const wide = (text, px) => { pen.font = `${px}px -apple-system`; return pen.measureText(text).width; };
/** How many faces stand in a row, on the start page and in a search: four, or three when a first name on the start page would not fit. */
const inRow = () => (close.every((p) => first(p.name).split(" ").every((t) => wide(t, 9) <= cell(FACES))) ? FACES : FACES - 1);
function nameSize(name) {
  const parts = innerWidth <= 290 ? name.split(" ") : [name];
  return [10, 9.5, 9].find((px) => parts.every((t) => wide(t, px) <= cell(inRow())));
}
/** Before your first own search: three searches with the people that you write with most, and each of them finds something. */
let tried = null;
function tries() {
  if (day.searched || !close.length) return [];
  if (tried) return tried;
  const word = /\b(dinner|lunch|birthday|flight|tickets|party|movie|trip|weekend|address|game)\b/i, all = [];
  const sent = (type, says) => (p) => typed(index, type).some((d) => !d.me && d.chatId === p.id) && `${says} from ${first(p.name)}`;
  const said = (p) => { const l = index.chats.get(p.id); for (let i = l.length - 1; i >= 0; i--) { const w = !l[i].me && word.exec(l[i].text)?.[1].toLowerCase(); if (w) return /address|birthday|flight|tickets|party/.test(w) ? `${first(p.name)}’s ${w}` : `${w} with ${first(p.name)}`; } };
  for (const kind of [sent("photos", "photos"), said, sent("links", "links")]) for (const p of close) {
    const text = !all.some((t) => t.includes(first(p.name))) && kind(p);
    if (text && collect(index, text).messages.length + collect(index, text).photos.length + collect(index, text).links.length) { all.push(text); break; }
  }
  return (tried = all);
}
const nameTag = (name, html) => `<span${nameSize(name) === 10 ? "" : ` style="font-size:${nameSize(name) ?? 9}px"`}>${html}</span>`;
const friendHTML = (r, i) => `<div class="person friend${chosen(i)}" ${option(i)} title="Search only the texts with ${esc(r.name)}">${avatarOf(r.id, r.name)}${nameTag(first(r.name), esc(first(r.name)))}</div>`;
/** The start page: the same row of faces as in a search, so nothing jumps when one starts to type. While iFind reads the texts, empty circles keep the place of the people. */
function startHTML() {
  const of = (kind, html) => rows.map((r, i) => (r.kind === kind ? html(r, i) : "")).join("");
  const people = of("friend", friendHTML) || (loading ? `<div class="person"><div class="avatar"><i class="wait"></i></div><span>&nbsp;</span></div>`.repeat(day.ids?.length ?? 0) : ""), old = of("recent", recentHTML);
  return (people && `<div class="talk"><div class="kind"><b>People</b></div><div class="faces" style="--columns:${inRow()}">${people}</div></div>`)
    + (old && `<div class="head"><span>${recent.length ? `Recent searches</span><button data-act="forget" tabindex="-1">Clear</button>` : "Try</span>"}</div>${old}`);
}

// ---------- drawing ----------

/** Motion that shows where something went. None for whoever wants none, and none in a test: in a window off the screen it would never end. */
const still = () => matchMedia("(prefers-reduced-motion: reduce)").matches || document.documentElement.classList.contains("e2e");
const FAST = 120, MOVE = 220; // the two times of mac.css
const move = (el, steps, duration, part, delay = 0) => { if (!still()) el.animate(steps, { duration, delay, fill: "backwards", easing: "cubic-bezier(.2, .8, .2, 1)", pseudoElement: part }); };
/** The blue slides from the filter that was on to the one that is on now. */
function slide(old) {
  const now = chips.querySelector(".chip.on")?.getBoundingClientRect();
  if (old && now && old.left !== now.left) move(chips.querySelector(".chip.on"), [{ transform: `translateX(${old.left - now.left + (old.width - now.width) / 2}px) scaleX(${old.width / now.width})` }, { transform: "none" }], MOVE, "::before");
}
const reads = () => `Reading your messages…${percent > 0 ? ` ${percent}%` : ""}`;
function drawBar() {
  const blue = chips.querySelector(".chip.on")?.getBoundingClientRect();
  pills.innerHTML = tokens.map((t, i) => isSpot(t) ? "" : `<button class="pill" data-pill="${i}" title="Remove" tabindex="-1">${esc(t.label)}</button>`).join("");
  const only = tokens.filter((t) => (t.k === "from" || t.k === "in") && !/^(me|them)$/.test(t.v)); // Maya is picked: say what the empty field is for
  const what = tab === "all" ? "texts" : TITLES[tab].toLowerCase(); // a blue filter searches only its own kind
  input.placeholder = loading || percent >= 0 ? reads() : questions.placeholder() ?? (spots().length && tab === "all" ? `Find ${/^with/.test(within()) ? "in texts " : ""}${within()}` : only.length === 1 ? `Find a ${what.slice(0, -1)}` : `Find in your ${what}`);
  drawSpots();
  const alone = only.length === 1 && !!only[0].exact && !found?.elsewhere, group = !!index.groups?.has(only[0]?.v); // elsewhere: the texts below are from other chats
  list.classList.toggle("one", alone && !group);
  list.classList.toggle("onegroup", alone && group);
  $(".clear").hidden = !active();
  document.body.classList.toggle("unasked", questions.unasked()); // Ask: a question is typed, and return was not pressed yet
  $(".keys").hidden = active() || loading || percent >= 0;
  $("#older").hidden = percent < 0 || !active();
  $("#older").textContent = reads();
  // The filters are always there, except one that has nothing in any text. They look the same whatever is typed: pale ones look switched off, and change at every letter.
  // Blue is only the one that was clicked, also when the words are nowhere but in links: a second click has to take it off.
  if (put(chips, TABS.slice(1).filter((t) => loading || t === tab || typed(index, t).length).map((t) => `<button class="chip${t === tab ? " on" : ""}" data-tab="${t}" title="${TITLES[t]}" aria-label="${TITLES[t]}" aria-pressed="${t === tab}" tabindex="-1"><i class="i-${t}"></i><span>${TITLES[t]}</span></button>`).join(""))) { fitChips(); slide(blue); }
}
/** One line at any width: icons with names, then names, then icons. */
function fitChips() {
  const last = chips.lastElementChild, end = chips.clientWidth - parseFloat(getComputedStyle(chips).paddingRight); // a row that is too long hides its margin first
  if (last) for (const show of ["both", "names", "icons"]) { chips.dataset.show = show; if (last.offsetLeft + last.offsetWidth <= end) break; }
}
let fitted = 0, held = null, sized = 0; // held: the first row in view and where it stands. It stays there when the window gets another width, and when a new text comes above it
/** Puts that row back to where it stood. */
function keepPlace() {
  const el = held && list.querySelector(`[data-i="${rows.findIndex((r) => keyOf(r) === held.key)}"]`);
  if (el) list.scrollTop += el.getBoundingClientRect().top - list.getBoundingClientRect().top - held.y;
}
addEventListener("resize", () => {
  sized = performance.now();
  fitChips();
  keepPlace();
  clearTimeout(fitted);
  fitted = setTimeout(() => { if (found ? kind === "messages" && !down : !emptied()) { relay(); draw(true); } fill(); }, 150); // the texts for the new width
});
function hold() {
  if (performance.now() - sized < 300) return;
  const top = list.getBoundingClientRect().top, el = list.scrollTop > 4 && [6, 22, 44].map((down) => document.elementFromPoint(40, top + down)?.closest("[data-i]")).find(Boolean); // 22: past a gap between two cards, 44: past the name of a month
  held = el ? { key: keyOf(rows[el.dataset.i]), y: el.getBoundingClientRect().top - top } : null;
}
/** A large window is full of cards, not only the first ones. And a moment later there is room to scroll fast: the end of the list always stays some screens ahead. */
function fill() {
  const cards = found && kind !== "messages" && rows.length;
  for (let n = 0; n < 9 && cards && shown < found[kind].length && list.scrollHeight <= list.clientHeight + 1; n++) grow();
  clearTimeout(filling);
  if (cards) filling = setTimeout(goOn, 60);
}
let filling = 0;
const goOn = () => { if (list.scrollTop + list.clientHeight > list.scrollHeight - (kind === "messages" ? 500 : 4 * list.clientHeight)) grow(); };

/** A list that is the same stays: no picture loads again, and nothing flickers while texts come in. */
const shownHTML = new WeakMap();
function put(el, html) { if (shownHTML.get(el) !== html) { el.innerHTML = html; shownHTML.set(el, html); return true; } return false; }

const lockedHTML = (text, act, button) => `<div class="note locked">${text}<button data-act="${act}" tabindex="-1">${button}</button></div>`;

/** Nothing is there. In a filter comes the way out of it, with the same words. */
function emptyHTML(text) {
  const chosen = spots().length === tokens.length ? within() : tokens.map((t) => t.label).join(" · "), only = esc(chosen), small = percent >= 0 ? "It may be in an older message." : !text ? only : tab !== "all" || only ? "" : "Try another word, a name or a date.";
  return `<div class="empty"><b>No ${tab === "all" ? "results" : TITLES[tab].toLowerCase()}${percent >= 0 ? " yet" : ""}${text ? ` for “${esc(text)}”${only ? ` ${only}` : ""}` : ""}</b>${small}${tab !== "all" ? `<button data-act="all" tabindex="-1">Search Everything</button>` : text && only ? `<button data-act="anyone" tabindex="-1">Search All Texts</button>` : ""}</div>`;
}

function draw(keep = false) {
  drawBar();
  const text = query, top = list.scrollTop;
  let html;
  dated = !!found && (kind === "photos" || kind === "links") && !found.inside && found[kind].every((r, i, all) => !i || r.doc.t <= all[i - 1].doc.t);
  if (!found) html = startHTML();
  else if (!rows.length) html = emptyHTML(text);
  else html = kind === "messages" ? messagesHTML() : `${tab === "all" ? `<div class="kind"><b>${TITLES[kind]}</b></div>` : ""}<div class="grid ${kind}">${cardsHTML()}</div>`; // a blue filter is its own heading
  if (put(list, html)) near.disconnect();
  if (kind === "messages") { hug(); restParts(); }
  list.querySelectorAll(".note").forEach((n) => n.remove());
  if (found && rows.length && shown >= found[kind].length && found[kind].length >= MOST) endNote();
  if (found?.q && kind === "messages" && rows.length && !found.messages.length) list.querySelector(".faces, .mates")?.insertAdjacentHTML("afterend", `<div class="note">No text says “${esc(text)}”.</div>`); // only a person has this name
  if (found?.q && kind === "messages" && found.messages.length && (found.missing.length || none)) list.querySelector(".talk")?.insertAdjacentHTML("afterbegin", found.missing.length ? `<div class="note">${esc(`No text says ${quoted(found.missing).join(" or ")}${index.whole ? "" : " yet"}.`)}</div>` : noneHTML());
  if (!found && locked.includes("names")) list.insertAdjacentHTML("beforeend", lockedHTML("iFind cannot read your contacts, so you see numbers in place of names.", "contacts", "Open Settings"));
  const shut = locked.includes("files"), pictures = tab === "photos" || tab === "files";
  if (shut && pictures) list.insertAdjacentHTML("afterbegin", lockedHTML("macOS keeps the photos and files of your texts in a folder of their own, and it is still locked.", "files", "Choose Folder"));
  const blind = pictures && !shut ? unseen(index, found, away, tab, filter()) : 0;
  if (blind) list.insertAdjacentHTML("beforeend", `<div class="note cloud" title="To load them: open the chat in Messages, open its info, and click Download."><i></i>Not searched: ${blind.toLocaleString()} ${{ photos: ["photo", "photos"], files: ["file", "files"] }[tab][blind === 1 ? 0 : 1]} only in iCloud</div>`);
  list.scrollTop = keep ? top : 0;
  if (keep) keepPlace(); else held = null;
  point();
  watch();
  filmLengths();
  fill();
  feel();
}

function select(i, { scroll = true } = {}) {
  if (!rows.length) return;
  selected = Math.min(rows.length - 1, Math.max(0, i));
  touched = true;
  box();
  if (scroll) list.querySelector(".sel")?.scrollIntoView({ block: "nearest" });
}
function box() {
  for (const el of list.querySelectorAll(`.sel, [aria-selected=true], [data-i="${selected}"]`)) { const i = Number(el.dataset.i); el.classList.toggle("sel", boxed(i)); el.ariaSelected = String(i === selected); } // VoiceOver says which one enter opens, also without a box
  shownHTML.delete(list);
  point();
}
/** The keyboard stays in the field, so the field tells VoiceOver which row the arrows are on. */
function point() { if (touched && rows[selected]) input.setAttribute("aria-activedescendant", `r${selected}`); else input.removeAttribute("aria-activedescendant"); }
/** The same results in another layout: what was chosen stays chosen, if it is still there. */
function relay() {
  const key = touched ? keyOf(rows[selected]) : null;
  rows = layout();
  selected = rows.findIndex((r) => keyOf(r) === key);
  if (selected < 0) { touched = false; selected = untouched(); }
}

const linkify = (html) => html.replace(/(https?:\/\/[^\s<]+|\bwww\.[^\s<]+)/g, (u) => {
  const tail = u.match(/(?:&(?:gt|lt|quot|#39|amp);|[).,!?:;])+$/)?.[0] ?? "";
  const url = u.slice(0, u.length - tail.length);
  return `<a href="#" data-url="${url}">${url}</a>${tail}`;
});

const endNote = () => list.insertAdjacentHTML("beforeend", `<div class="note">iFind lists ${MOST.toLocaleString()} at most. Add a word, a name or a date to see the others.</div>`);
function grow() {
  if (!found || !rows.length || shown >= found[kind].length || (kind === "messages" && shown === FEW)) return;
  const more = found[kind].slice(shown, shown + 60), first = rows.length, bubbles = list.querySelectorAll(".bubble").length;
  rows.push(...more);
  headings();
  const html = kind === "messages" ? `<div>${more.map((r, k) => bubbleHTML(r, first + k)).join("")}</div>` : cardsHTML(first);
  list.querySelector(".grid, .talk").insertAdjacentHTML("beforeend", html);
  if (kind === "messages") { hug(bubbles); restParts(); } else { watch(first); filmLengths(); }
  shown += 60;
  if (shown >= found[kind].length && found[kind].length >= MOST) endNote();
  shownHTML.delete(list);
}
list.addEventListener("scroll", () => { clearTimeout(rest); rest = setTimeout(feel, 80); hold(); goOn(); }); // a long list grows while one scrolls, at its end only

// ---------- what a click or a key does ----------

/** Messages opens its own links: a person, or one text (it scrolls there). */
function openLink(url) { window.__opened = url; post({ kind: "open", url }); }
function openInMessages(r = rows[selected]) {
  const d = r && (r.doc ?? lastOf(r));
  if (!d) return;
  if (!touched) select(rows.indexOf(r)); // enter right after the words: now it has its box
  if (d.from || !d.group) day.opened = [...(day.opened ?? []), [d.from ?? d.chatId, Date.now()]].slice(-200);
  noteOpened(r);
  remember();
  keep();
  openLink(`sms://open?message-guid=${encodeURIComponent(d.guid)}`);
}
function openThing(r = rows[selected]) {
  if (!r) return;
  if (r.address || r.url || r.file) noteOpened(r);
  if (r.address) { remember(); openLink(`https://maps.apple.com/?q=${encodeURIComponent(r.address)}`); }
  else if (r.url) { remember(); openLink(/^https?:/i.test(r.url) ? r.url : `https://${r.url}`); }
  else if (r.file) { remember(); post({ kind: "openFile", id: r.file.id }); }
  else openInMessages(r);
}
function act(r = rows[selected]) {
  if (!r) return;
  if (r.kind === "friend") { addToken({ k: "in", v: r.name, exact: true, label: first(r.name) }); run(); input.focus(); return; }
  if (r.kind === "recent") { input.value = r.again.text; tokens = [...(r.again.pills ?? [])]; tab = r.again.tab ?? "all"; search(true); return; }
  openInMessages(r);
}
/** How often the row at the top was the one that you opened, of all. Two numbers, no word of a search. */
function noteOpened(r) {
  if (!found?.q || !r.doc) return;
  const [top, all] = day.first ?? [0, 0];
  day.first = [top + (rows.find((x) => x.doc) === r ? 1 : 0), all + 1];
}
/** A search that led somewhere is worth keeping. */
function remember() {
  const text = input.value.trim();
  if (text.length < 2) return;
  const now = { text, pills: [...tokens], tab }, same = pack(now).toLowerCase();
  recent = [now, ...recent.filter((x) => pack(x).toLowerCase() !== same)].slice(0, 5);
  day.searched = true;
  keep();
}
function onlyFrom(name) {
  const q = found?.q, words = new Set(q ? [...(q.said ?? []), q.typing].filter(Boolean) : wordsIn(input.value));
  input.value = input.value.split(/\s+/).filter((w) => !words.has(fold(w.toLowerCase()).replace(/[^\p{L}\p{N}]/gu, "")) && !/^(from|by)$/i.test(w)).join(" ");
  const k = index.groups.has(name) ? "in" : "from";
  addToken({ k, v: name, exact: true, label: `${k} ${first(name)}` });
  search(true);
}
function setTab(t) {
  kept = false;
  tab = t === tab ? "all" : t; // a second click takes the filter off
  run();
  input.focus();
}
function clearAll() { kept = false; timed = null; input.value = ""; tokens = []; tab = "all"; run(); input.focus(); }

// A key that acts on the results first runs the search that is still waiting, or it would act on the ones before.
let timer = 0, pause = 0, kept = false, typedAt = -Infinity;
const flush = () => { if (timer || asking || pause) run(); };
input.addEventListener("input", () => {
  if (kept) { tokens = []; tab = "all"; kept = false; } // typing over the last search starts a new one, without its filters
  clearTimeout(pause); pause = 0; typedAt = performance.now();
  timer ||= setTimeout(search); // at once. Letters that come while a search runs have one search together
});
$(".clear").addEventListener("click", clearAll);
// The field keeps the keyboard. But a press on a photo or a document can become a drag, and WebKit starts none from a press that the page stops. So there the field takes the keyboard back right after it.
document.addEventListener("mousedown", (e) => {
  if (e.target.closest("[draggable]")) setTimeout(() => input.focus({ preventScroll: true })); else if (e.target.closest("button, [data-i]")) e.preventDefault();
  else if (e.target !== input && e.target.closest(".bar")) { e.preventDefault(); input.focus(); } // the text is only half as high as the field: the rest of it is the field too
});
document.addEventListener("click", (e) => {
  kept = false;
  const at = (s) => e.target.closest(s);
  const pill = at("[data-pill]"), t = at("[data-tab]"), spot = at(".spot"), action = at("[data-act]")?.dataset.act;
  if (pill) { tokens.splice(Number(pill.dataset.pill), 1); run(); input.focus(); }
  else if (t) setTab(t.dataset.tab);
  else if (spot) { if ("ask" in spot.dataset) questions.take(query); else if ("time" in spot.dataset) keepTime(); else keepTo(spot.dataset.in, e.shiftKey); }
  else if (action === "more" || action === "less") unfold(action === "more");
  else if (action === "people") { listed = !listed; relay(); draw(true); }
  else if (action === "drop") { const gone = rows[Number(at("[data-i]").dataset.i)].again; recent = recent.filter((r) => r !== gone); keep(); at(".row").classList.add("gone"); input.focus(); }
  else if (action === "all") setTab(tab);
  else if (action === "anyone") { tokens = []; run(); input.focus(); }
  else if (action === "settings") post({ kind: "settings" });
  else if (action === "contacts") post({ kind: "settings", page: "contacts" });
  else if (action === "folder" || action === "files") post({ kind: "folder", files: action === "files" });
  else if (action === "forget") { recent = []; keep(); run(); input.focus(); }
});
// A search that was taken away leaves its place empty, so that no other row moves under the pointer. When the pointer leaves the list, or a key comes, they close up.
const emptied = () => !!list.querySelector(".gone");
// A press chooses the row at once, and the click opens it: Messages beside it shows that text. Let go somewhere else, and what was chosen before is chosen again.
let pressed = null; // what was chosen before
const rowAt = (e) => !e.target.closest("button") && e.target.closest("[data-i]"), pick = (el) => select(Number(el.dataset.i), { scroll: false });
list.addEventListener("mousedown", (e) => { const el = down && rowAt(e); if (el) { pressed = [selected, touched]; pick(el); } });
list.addEventListener("click", (e) => { const el = rowAt(e); if (el) { pressed = null; pick(el); act(); } });
addEventListener("mouseup", () => setTimeout(() => { if (pressed) { [selected, touched] = pressed; pressed = null; box(); } }), true); // the click comes right after the mouseup

// A right click: the app opens a menu with the words of Messages (main.swift). WebKit's own one ("Reload", "Download Image") shows only in the field, where it is the right one.
let menu = null; // while it is open: what it can do, and what was chosen before
addEventListener("contextmenu", (e) => {
  if (e.target === input) return;
  e.preventDefault();
  const el = e.target.closest("[data-i]"), r = el && rows[Number(el.dataset.i)];
  if (!r?.doc) return;
  const copy = (what) => ["Copy", () => post(what)], open = (name) => [name, () => openThing(r)];
  const more = r.address ? [open("Open in Maps"), copy({ kind: "copy", text: r.address })] : r.url ? [open("Open Link"), copy({ kind: "copy", text: r.url })]
    : r.kind === "places" ? [] : r.file ? [open("Open"), copy({ kind: "copyFile", id: r.file.id }), ["Show in Finder", () => post({ kind: "revealFile", id: r.file.id })]] : [copy({ kind: "copy", text: r.doc.text })];
  menu = { does: [["Show in Conversation", () => act()], ...(more.length ? [["-"], ...more] : [])], before: [selected, touched] };
  pick(el);
  post({ kind: "menu", names: menu.does.map(([name]) => name) });
});
/** The menu is closed. Only the text that is now open in Messages stays chosen. */
window.__picked = (i) => {
  const { does, before } = menu;
  menu = null;
  if (i !== 0) { [selected, touched] = before; box(); }
  does[i]?.[1]();
};

// A photo or a document that one drags out goes along as the file itself: the app starts that drag (main.swift). WebKit would take the small picture of the card.
addEventListener("dragstart", (e) => {
  const el = e.target.closest?.("[data-i]"), r = el && rows[Number(el.dataset.i)];
  e.preventDefault();
  if (r?.file) post({ kind: "drag", id: r.file.id });
});

/** All texts, or the first five again. */
function unfold(all) {
  shown = all ? 60 : FEW;
  relay();
  draw(all);
  if (all) [...list.querySelectorAll(".hit")].slice(few(found.messages, query)).slice(0, 12).forEach((el) => move(el, [{ opacity: 0, transform: "translateY(4px)" }, {}], FAST));
}
/** In a grid of photos and in the row of faces the arrows go to the one above, below or next to it. Down from the last of the first five shows all texts. */
function step(key) {
  if (emptied()) run();
  if (!touched) { if (key === "ArrowDown") select(selected); return; } // the first arrow goes to the first result, not to the second
  if (key === "ArrowDown" && found && kind === "messages" && shown === FEW && found.messages.length > few(found.messages, query) && selected === rows.length - 1 && rows[selected].kind === "messages") unfold(true);
  const shot = list.querySelector(".card.sel, .person.sel"), across = key === "ArrowLeft" || key === "ArrowRight", d = key === "ArrowDown" || key === "ArrowRight" ? 1 : -1;
  if (across) return select(selected + d);
  if (!shot) return select(selected + d);
  const at = Number(shot.dataset.i), all = [...list.querySelectorAll("[data-i]")].slice(Math.max(0, at - 9), at + 10), a = shot.getBoundingClientRect(), mid = (r) => r.left + r.width / 2; // the row above or below stands near in the list too
  const next = all.map((el) => [el, el.getBoundingClientRect()]).filter(([, r]) => (d > 0 ? r.top > a.top + 5 : r.top < a.top - 5)).sort(([, x], [, y]) => d * (x.top - y.top) || Math.abs(mid(x) - mid(a)) - Math.abs(mid(y) - mid(a)))[0];
  if (next) select(Number(next[0].dataset.i));
}

document.addEventListener("keydown", (e) => {
  if (e.isComposing || e.keyCode === 229) return; // this key belongs to the Chinese or Japanese word being typed
  const cmd = e.metaKey || e.ctrlKey, done = () => e.preventDefault(), start = input.selectionStart === 0 && input.selectionEnd === 0;
  if (!$("#gate").hidden) { // Return presses the blue button. Escape does nothing: whoever opened iFind just now would look for it
    if (e.key === "Enter" && !document.activeElement?.closest("#gate button, #gate summary")) { done(); $("#gate [data-way]:not([hidden]) .primary")?.click(); }
    return;
  }
  const near = cmd && e.key === "f" && document.activeElement === input && (found?.q ? tab === "all" : atStart && !spots().length) ? inSight() : []; // command F: only the first of these chats, then the next one, and escape for all again. Before a word the open one
  if (near.length) { done(); flush(); keepTo(near[(near.findIndex((c) => spots().some((t) => t.v === c.name)) + 1) % near.length].name); input.select(); return; }
  if (cmd && (e.key === "k" || e.key === "f")) { done(); focusSearch(); return; }
  if (cmd && /^[1-5]$/.test(e.key)) { done(); const t = TABS[Number(e.key) - 1]; if (t !== tab) setTab(t); return; }
  if (cmd && (e.key === "o" || e.key === "Enter")) { done(); flush(); settled(() => openThing()); return; }
  if (cmd && e.key === "c" && input.selectionStart === input.selectionEnd && getSelection().isCollapsed && rows[selected]?.doc) { done(); post({ kind: "copy", text: rows[selected].url ?? rows[selected].doc.text }); return; }
  if (e.key === "Escape" && (spots().length || timed?.on) && input.value.trim()) { done(); timed = null; allChats(); return; } // the word stays
  if (e.key === "Escape") { done(); if (active()) clearAll(); else post({ kind: "hide" }); return; }
  if (cmd || e.altKey) return;
  if (document.activeElement !== input && (e.key.length === 1 || e.key === "Backspace")) input.focus(); // after a click in the conversation
  if (["ArrowDown", "ArrowUp", "Enter", "Tab"].includes(e.key)) flush();
  if (e.key !== "Shift" && e.key.length > 1 && !(e.key === "Backspace" && input.value && input.selectionStart === 0 && input.selectionEnd === input.value.length)) kept = false;
  if (e.key === "ArrowDown" || e.key === "ArrowUp") { done(); step(e.key); return; }
  if ((e.key === "ArrowRight" || e.key === "ArrowLeft") && list.querySelector(".card.sel, .person.sel") && !e.shiftKey && (touched || !input.value) && (e.key === "ArrowLeft" || input.selectionStart === input.value.length)) { done(); step(e.key); return; }
  if (e.key === "Enter") { done(); if (FILTER.test(input.value)) { takeTyped(true); run(); } else settled(() => act()); return; }
  if (e.key === "Tab") {
    done();
    if (rows[selected]?.kind === "friend") return act();
    if (["person", "group"].includes(rows[selected]?.kind)) return onlyFrom(rows[selected].name);
    if (tab === "all" && (found?.q?.terms.length || found?.q?.range) && !where.hidden) { // with a word or a time from chat to chat. Past either end stand all of them. The filters have command 2 to 5
      const all = withWords(), at = all.findIndex((c) => spots().some((t) => t.v === c.name)), to = all[at < 0 && e.shiftKey ? all.length - 1 : at + (e.shiftKey ? -1 : 1)];
      return to ? keepTo(to.name) : allChats();
    }
    const there = TABS.filter((t) => t === "all" || (found ? found[t] : typed(index, t)).length), at = there.indexOf(tab) + (e.shiftKey ? -1 : 1);
    if (there.length > 1) { tab = there[(at + there.length) % there.length]; run(); }
    return;
  }
  if (e.key === "Backspace" && start) { if (tokens.length) { tokens.pop(); run(); } else if (tab !== "all") { tab = "all"; run(); } }
});

/** Does macOS show scroll bars that take room? With a mouse it does, and he can plug one in at any time. */
function bars() {
  const probe = document.createElement("div");
  probe.style.cssText = "position: absolute; visibility: hidden; overflow: scroll; width: 50px; height: 50px";
  document.documentElement.append(probe); // not into the body: the first page, which asks for access, hides all that stands there, and then nothing takes room
  document.documentElement.classList.toggle("bars", probe.offsetWidth > probe.clientWidth);
  probe.remove();
}
bars();
addEventListener("focus", bars);
window.focusSearch = () => { kept = active(); input.focus(); input.select(); if (openId && !atStart) { atStart = true; if (!loading) drawSpots(); } askOpen(); };
addEventListener("focus", askOpen); // you clicked in iFind beside Messages, and may have opened another chat since
/** names: somebody just let iFind read Contacts, so every text gets another name. */
window.__wake = (names) => { askOpen(); if (gateTimer) load(); else if (!loading && names && !active()) location.reload(); else if (!loading && percent < 0) poll(); };

// ---------- loading and live updates ----------

const batch = async (after, limit, stamp = "", newest = "") => (await fetch(`ifind://app/api/batch?after=${after}&limit=${limit}&stamp=${encodeURIComponent(stamp)}${newest}`)).json();

/** What macOS keeps from iFind now. Says whether that is new. */
function locks(now = []) {
  if (String(now) === String(locked)) return false;
  locked = now;
  document.documentElement.classList.toggle("locked", locked.includes("files"));
  return shownHTML.delete(list), true;
}

/** What iFind read inside links, photos and files so far. */
let insides = 0;
async function loadInsides() {
  let got = 0;
  for (;;) {
    const b = await (await fetch(`ifind://app/api/insides?after=${insides}`)).json();
    reading = b.left ?? 0;
    learn(b.meaning ?? 0);
    if (locks(b.locked)) got++;
    if ((b.cloud ?? 0) !== awayVersion) {
      away = new Set(await (await fetch("ifind://app/api/cloud")).json());
      awayVersion = b.cloud;
      shownHTML.delete(list); // a picture that was missing may be here now
      got++;
    }
    if (!b.rows?.length) break;
    insides = b.seq;
    got += index.enrich(b.rows);
    if (b.rows.length < 1000) break;
  }
  return got;
}

/** The first minutes after an install, or with a new model, the search by meaning does not know all texts yet. When it does, an open search asks again. The menu says how many are left. */
let learning = 0;
function learn(left) {
  const was = learning;
  learning = left;
  if (was && !learning && found?.q) askMeaning(found.q, true);
}

function named() {
  for (const [id, l] of index.chats) { const old = index.chats.get(chatOf.get(l[0].chat)); if (!old || l.length > old.length) chatOf.set(l[0].chat, id); }
  for (const d of index.docs) lastBy.set(d.sender, d);
}

/** The app awaits this (main.swift): else macOS lets a page that nobody sees build its index at the slowest pace there is, and on a busy Mac that takes up to seven times as long. */
function load() { window.__busy = readAll(); post({ kind: "busy" }); }

const FIRST = 10000, PART = 5000;
/** The newest texts come first, and with them one can search at once. */
async function readAll() {
  clearTimeout(gateTimer);
  gateTimer = 0;
  run(); // the field, the filters and the last searches are there at once
  const b = await batch(0, FIRST, "", "&newest=1");
  document.documentElement.classList.remove("new");
  if (b.again) return location.reload(); // iFind has the last searches only now (remembersNow)
  if (b.error) return gate(b);
  if (!b.total) return gate({ way: "none" });
  $("#gate").hidden = true;
  locks(b.locked);
  index.aliases = Object.assign(Object.create(null), b.aliases); firstNames = Object.assign(Object.create(null), b.first); // a group can be called "constructor"
  namesStamp = b.names;
  const photos = loadFaces(b.faces);
  index.add(b.rows);
  index.whole = !!b.whole; // else no word is read as a slip yet
  maxRowID = b.max; cameIn = sum({}, b.seen); dark = b.dark; endRow = b.total;
  if (!b.whole || b.broken) {
    percent = 0;
    await photos;
    index.people(); named(); closest(true);
    loading = false;
    run();
    window.__firstMs = Math.round(performance.now());
    const refused = await readOlder() ?? (await misses() || holes ? await readOlder(1e9) : null);
    if (refused) { loading = true; percent = -1; return gate(refused); }
  }
  await Promise.all([photos, loadInsides().catch(() => 0), tell().catch(() => 0)]);
  index.people();
  named();
  percent = -1;
  closest();
  if (loading) { loading = false; run(); } else { drawBar(); rerun(); if (found?.missing?.length) askMeaning(found.q, true); } // now that all texts are in, a word that none has may be a slip
  window.__loadMs = Math.round(performance.now());
  post({ kind: "ready" });
  poll();
}

/** Then all of them, the newest too, into an index of their own, in the order of the database: so in the end every search finds the same as without that first step. */
async function readOlder(part = PART) {
  let odd = 0, broken = false, last = 0, after = 0; const rows = {}; // nothing of this counts before all is in
  const all = Object.assign(new MessageIndex(), { aliases: index.aliases, members: index.members, related: index.related, meaning: index.meaning, whole: false });
  for (let next = batch(0, part); next;) {
    const b = await next;
    if (b.error) return b;
    next = b.max > after && b.max < b.total ? batch(b.max, part) : null; // the app reads it meanwhile
    sum(rows, b.seen); odd += b.dark; broken ||= b.broken; last = b.total;
    after = Math.max(after, b.max);
    for (let i = 0; i < b.rows.length; i += 200) {
      all.add(b.rows.slice(i, i + 200));
      await breathe();
      while (performance.now() - typedAt < 400) await sleep(100);
    }
    percent = Math.min(99, Math.round((100 * after) / Math.max(1, b.total)));
    if (input.placeholder.startsWith("Reading")) input.placeholder = reads();
    $("#older").textContent = reads();
  }
  all.chats; all.people(); all.sortedVocab(); // now, and not with the first letter
  if (part > PART && broken) return; // the database stopped on the way in this one go too: what the portions brought is more
  index = all; cameIn = rows; dark = odd; holes = broken; maxRowID = after; endRow = last;
  for (const l of leftAt.values()) l.drawn = ""; // a text was edited or deleted: the lists that you come back to are drawn anew, at the same place
  broad = { key: "" }; // and the search in all chats is made anew: there are as many texts as before, so its key would be the same
}

/** A gap in the database must not cost the texts behind it, and nobody would see that. So each row that belongs to a chat is counted once more in another way, without portions. When some are missing, all is read again in one go.
 *  In a running app that happens too: iCloud brings thousands of rows, and their chat later. */
let cameIn = {}, dark = 0, endRow = 0, countedAt = 0, unsure = 0, holes = false; // rows with a chat that came in, for each month (ChatDB.month), texts in a form that iFind does not know, and the last row of the database then. holes: it stopped on the way, also the second time, so photos and files can be missing too, and no count finds those
async function misses() {
  countedAt = performance.now();
  const { rows } = await (await fetch(`ifind://app/api/rows?to=${endRow}`)).json();
  let lost = 0;
  if (!rows) return null; // the count itself stopped, so nobody knows
  for (const [month, n] of Object.entries({ ...Object.fromEntries(Object.keys(cameIn).map((m) => [m, 0])), ...rows })) { lost += Math.max(0, n - (cameIn[month] ?? 0)); if (cameIn[month] > n) { cameIn[month] = n; gone = true; } } // more came in than are there: some were deleted
  return lost;
}
const sum = (into, more) => { for (const [month, n] of Object.entries(more)) into[month] = (into[month] ?? 0) + n; return into; };
/** Read again, and still some are missing: then one line says so. A few can be on their way. */
const tell = async () => {
  const lost = await misses();
  if (lost == null && ++unsure < 3) { countedAt = -1e9; index.whole ??= true; return; } // Messages wrote at that moment: count again in three seconds, and say nothing yet
  if (lost != null) unsure = 0;
  index.whole = $("#missing").hidden = !holes && dark + (lost ?? 10) < 10;
}; // whole: only then "No text says ..." is true, and a word that none has may be a slip
/** Lets what one does go first: a letter, a click, a scroll. A timer would take 4 ms each time. */
const turn = new MessageChannel(), turns = [];
turn.port1.onmessage = () => turns.shift()();
const breathe = () => new Promise((go) => { turns.push(go); turn.port2.postMessage(0); });

let gateTimer = 0;
/** iFind cannot read the texts. `way`: which of the words in index.html help on this Mac now. */
function gate({ error, way = "error" }) {
  $("#gate").hidden = false;
  for (const el of document.querySelectorAll("#gate [data-way]")) el.hidden = el.dataset.way !== way;
  $("#gateError").textContent = way === "error" ? `Reason: ${error}` : "";
  gateTimer = setTimeout(load, 3000);
  post({ kind: "ready" });
}

let stamp = "", polling = false, again = false, anew = false, net = 0; // anew: all texts are read again
let refused = 0; // how often in a row macOS did not let iFind read the texts
let gone = false; // somebody deleted texts in Messages: `misses` counts fewer rows than came in
const edits = new Map(); // what was edited while iFind runs, so that no text is the reason twice
const asked = new Set(); // new chats whose picture was already asked for
async function poll() {
  if (polling) { again = true; return; }
  polling = true;
  try {
    const was = reading, read = await loadInsides();
    const b = await batch(maxRowID, 5000, stamp);
    let changed = read > 0 || (was > 0) !== (reading > 0);
    refused = b.way ? refused + 1 : 0;
    if (refused > 2) return location.reload(); // somebody took the access away: no text stays here, and the page says what to do
    if (!b.same && !b.error) {
      // Contacts changed: every text needs its new name, so load again, but not under someone's search.
      if (b.names !== namesStamp && !active()) return location.reload();
      const added = b.max > maxRowID && b.rows.length && index.add(b.rows), more = b.max > maxRowID && b.max < b.total; // more: this was one portion, and the next one follows at once
      maxRowID = b.max; sum(cameIn, b.seen); dark += b.dark; endRow = b.total; holes ||= b.broken;
      const newChat = b.rows.some((r) => !faces[r.chatId] && !asked.has(r.chatId) && asked.add(r.chatId));
      const redraw = b.faces !== facesStamp || newChat || b.groupEvent;
      if (redraw) await loadFaces(b.faces);
      for (const [guid, text] of b.changed ?? []) { // edited, or unsent: then it is empty. All is read again, once for each change: that takes a second or two, and happens a few times a day
        const d = index.byGuid.get(guid);
        if (d && (d.text !== text || (!text && d.files.length)) && edits.get(guid) !== text) { edits.set(guid, text); anew = true; }
      }
      if (added) { index.people(); named(); if (!$("#missing").hidden) countedAt = -1e9; } // maybe that was all that the line speaks of
      if (more) again = true; else if (b.names === namesStamp && !b.broken) stamp = b.stamp; // seen, now that everything is in. New names wait for the end of a search
      changed ||= added || redraw;
    }
    const due = !again && performance.now() - countedAt > 600000;
    if (due && (await misses() || holes || gone)) { anew = true; gone = false; }
    if (due || anew) {
      if (anew) {
        const before = index;
        await readOlder(1e9);
        percent = -1;
        if (index !== before) { anew = false; insides = 0; await loadInsides(); index.people(); named(); changed = true; }
      }
      if (due) await tell();
    }
    if (changed) {
      closest();
      rerun();
      if (found?.q) setTimeout(() => found?.q && askMeaning(found.q, true), 2500); // a new text can mean what is asked now; it is read by then
    }
  } catch { /* try again next tick */ } finally {
    polling = false;
    clearTimeout(net);
    if (again) { again = false; poll(); } else net = setTimeout(poll, reading || learning || refused ? 3000 : 600000); // the app says when something is new (watchDatabase in main.swift). This is only the net, for what iFind still reads, and for texts that macOS just refused
  }
}

// Hooks for the scripted end-to-end run (mac/e2e/*.json).
const plainRow = (r) => ({ kind: r.kind, group: r.group, chat: r.doc?.chat ?? r.name ?? "", sender: r.doc?.sender ?? "", text: r.doc?.text ?? r.text ?? "", guid: r.doc?.guid, url: r.url, address: r.address, title: r.inside?.title, file: r.file?.name, reasons: r.reasons ?? [] });
window.__test = {
  type(text) { tokens = []; tab = "all"; input.value = text; if (/:/.test(text)) takeTyped(true); run(); },
  add(text) { input.value = text; run(); },
  key(key) { document.dispatchEvent(new KeyboardEvent("keydown", { key: key.replace(/^(Meta|Shift)\+/, ""), metaKey: key.startsWith("Meta+"), shiftKey: key.startsWith("Shift+"), bubbles: true, cancelable: true })); },
  tab: () => tab,
  keep: (name) => keepTo(name), // a click on this chat in the row
  slow(on) { slow = on; },
  rests: () => !polling && !reading && !learning,
  menu: () => menu?.does.map(([name]) => name).join(),
  query: () => query,
  first: () => day.first ?? [0, 0], // how often the row at the top was the one that was opened, of all
  times: () => rows.map((r) => r.doc?.t),
  tabs(t) { tokens = []; input.value = ""; tab = "all"; setTab(t); },
  tokens: () => tokens.map((t) => t.label),
  size: () => index.size,
  texts: () => index.docs.map(({ guid, chat, sender, t, text }) => ({ guid, chat, sender, t, text })),
  read: () => index.docs.filter((d) => d.inside).length,
  count: async () => { countedAt = -1e9; while (polling) await sleep(50); await poll(); }, // as ten minutes later
  stopped: async () => (await (await fetch("ifind://app/api/rows?to=0")).json()).stopped,
  counted: async () => [cameIn, (await (await fetch(`ifind://app/api/rows?to=${endRow}`)).json()).rows].map((l) => Object.values(l).reduce((a, n) => a + n, 0)).join(" of "),
  rows: () => rows.map(plainRow),
  /** The rows on the screen, then the rest of the messages. */
  results: () => [...rows.filter((r) => kind !== "messages" || TABS.indexOf(r.kind) < 1), ...(found?.messages.filter((m) => !rows.some((r) => keyOf(r) === keyOf(m))) ?? [])].map(plainRow),
  found: (kind) => (found?.[kind] ?? []).map((r) => plainRow({ kind, ...r })),
  timeQueries(qs) { return qs.map((q) => { const t = performance.now(); this.type(q); return [q, Math.round(performance.now() - t)]; }); },
  /** Do the groups stand one after the other, and in each of the first three the newest text on top? The last one stands by how well it fits. */
  inGroups: (kind = "messages") => (Array.isArray(kind) ? kind : found?.[kind] ?? []).every((r, i, some) => !i || r.group > some[i - 1].group || (r.group === some[i - 1].group && (r.group === 3 || r.doc.t <= some[i - 1].doc.t))),
  top: () => rows[0] ? `${plainRow(rows[0]).chat}: ${plainRow(rows[0]).text}` : "",
  /** Chat name|handle -> what its avatar draws: photo numbers, initials, "" or 🏢. */
  faces: () => Object.fromEntries([...index.chats.values()].map((l) => [`${l[0].chat}|${l[0].group ? "group" : l[0].handle}`, faces[l[0].chatId]])),
  linkHTML: (text) => linkify(esc(text)),
  aliases: () => JSON.stringify(index.aliases),
  setRecent(list) { recent = list.map(unpack); run(); },
  close: () => close.map((p) => p.name),
  /** The start page as it is while iFind reads the texts. */
  loading(on) { loading = on; run(); },
  older(n, text) { percent = n; input.value = text; run(); },
  /** Where each row stands. */
  places: () => JSON.stringify([...list.querySelectorAll("[data-i]")].map((el) => [keyOf(rows[el.dataset.i]), Math.round(el.getBoundingClientRect().top)])),
  /** Reads all texts again, and says what a search finds while only the newest are in. */
  async early(text) {
    index = new MessageIndex(); loading = true; load();
    while (loading) await sleep(1);
    input.value = text; typedAt = performance.now(); run(); // while one types, the older ones wait
    return { size: index.size, top: this.top(), says: $("#older").hidden ? "" : $("#older").textContent, places: this.places() };
  },
  firstName(name, short) { firstNames[name] = short; run(); },
  guid: (text) => index.docs.findLast((d) => d.text === text)?.guid,
  /** Draws the list again and says how many milliseconds that took. */
  redraw() { const t = performance.now(); shownHTML.delete(list); draw(true); list.offsetHeight; return Math.round(performance.now() - t); },
  kind: () => kind,
  about: (text) => index.parse(text).about,
  summary: () => JSON.stringify(rows.slice(0, 3).map((r) => { const p = plainRow(r); return `${p.chat}: ${p.text}${p.title ? ` [${p.title}]` : ""}${p.file ? ` [${p.file}]` : ""}`; })),
};

const questions = startAsk({ get index() { return index; }, older: () => loading || percent >= 0, input, post, esc, first, filter, tab: () => tab, bubble: bubbleHTML, hug, recent: recentHTML, redraw: drawBar, move, still, feel, search: () => run(),
  openWeb(url) { openLink(url); }, clear: () => clearAll(), friends: () => close.map((p) => p.name),
  openText: (d) => { openLink(`sms://open?message-guid=${encodeURIComponent(d.guid)}`); } }); // the other half of the switch, all of it in ask.js

if (document.hasFocus()) input.focus(); // the page came again while somebody was at it: new names, or macOS had ended it
// Which chat is open is asked before the first drawing. The app knows it in a moment; when not, the start page has no row for it.
await Promise.race([askOpen(), sleep(80)]);
atStart = !!openId;
load();
