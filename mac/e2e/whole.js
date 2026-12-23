// Is everything there? He knows a word, and perhaps the person. So he types the word, picks the person in the row of chats, and scrolls through all that was said.
// This goes the same way with many words from the made-up texts, in the page of the test build: the part "whole" of run.sh. It reads the texts in its own way, and asks the search nothing about words: small letters, no accents,
// and a typed word is there when a word of the text begins with it. `wrong` says what is wrong, for each of five questions.
// many: how many searches it makes from the texts. asked: search-queries.json, with typos, half words, names, numbers and emoji, and with what each one has to find, wherever it stands in the list.
// It waits for nothing by itself: macOS lets a page that nobody sees sleep between two steps of a script.
window.__whole = (many, asked) => {
  const T = window.__test, list = document.querySelector("#list");
  const plain = (text) => text.normalize("NFD").replace(/\p{M}/gu, "").replace(/\u2019/g, "'").toLowerCase(), wordsOf = (text) => plain(text).match(/[\p{L}\p{N}]+(?:'[\p{L}\p{N}]+)*/gu) ?? [];
  const texts = T.texts().map((d) => ({ ...d, words: wordsOf(d.text) })), byId = new Map(texts.map((d) => [d.guid, d])), names = new Set(texts.flatMap((d) => [...wordsOf(d.chat), ...wordsOf(d.sender)]));
  // "im" is I'm, and "mom" also stands in mom's.
  const parts = (word) => [word, word.replaceAll("'", ""), ...word.split("'")], same = (word, typed) => parts(word).includes(typed), begins = (word, typed) => parts(word).some((p) => p.startsWith(typed));
  /** How many other words stand between the typed ones, where they stand closest together. */
  const between = (words, typed, fits) => {
    let least = Infinity;
    for (let i = 0; i < words.length; i++) {
      const left = new Set(typed);
      for (let k = i; k < words.length && left.size; k++) {
        const one = [...left].find((w) => fits(words[k], w));
        if (one) left.delete(one);
        if (!left.size) least = Math.min(least, k - i + 1 - typed.length);
      }
    }
    return least;
  };
  /** 0: the very words, side by side. 1: the very words, close together. 2: they begin a word there, close together. 3: far apart. -1: one of them is missing. */
  const groupOf = (words, typed) => {
    if (words.some((_, i) => typed.every((w, k) => words[i + k] && same(words[i + k], w)))) return 0;
    if (typed.length > 1 && between(words, typed, same) <= 5) return 1;
    const others = between(words, typed, begins);
    return others === Infinity ? -1 : others <= 5 ? 2 : 3;
  };

  let seed = 7;
  const random = (n) => (seed = (seed * 48271) % 0x7fffffff) % n, searches = new Set();
  for (let i = 0; searches.size < many && i < 50 * many; i++) { // one, two or three words that stand side by side in a text, and in each third round only the beginning of the last one
    const { words } = texts[random(texts.length)], n = 1 + (searches.size % 3), at = random(Math.max(1, words.length)), some = words.slice(at, at + n);
    if (some.length < n || !some.every((w) => /^[a-z]{2,}$/.test(w) && !names.has(w))) continue; // a name says who
    if (searches.size % 9 > 5) some[n - 1] = some[n - 1].slice(0, 3);
    if (some.every((w, k) => some.every((v, j) => k === j || !v.startsWith(w)))) searches.add(some.join(" "));
  }

  const wrong = { missing: [], order: [], row: [], scroll: [], found: [] }, count = { searches: searches.size, chats: 0, rows: 0, buttons: 0, asked: asked.length };
  /** Does the list have all of these texts, each once, group after group and the newest first? mine: guid -> group. */
  const compare = (rows, mine, typed, where) => {
    const there = new Set(rows.map((r) => r.guid)), gone = [...mine.keys()].filter((guid) => !there.has(guid)), his = rows.filter((r) => mine.has(r.guid));
    if (gone.length) wrong.missing.push(`${where}: ${gone.length} of ${mine.size}, as "${byId.get(gone[0]).text.slice(0, 60)}"`);
    if (there.size < rows.length) wrong.order.push(`${where}: ${rows.length - there.size} stand there twice`);
    const bad = his.findIndex((r, i) => { const above = his[i - 1]; return r.group !== mine.get(r.guid) || (above && (above.group > r.group || (above.group === r.group && r.group < 3 && byId.get(above.guid).t < byId.get(r.guid).t))); });
    if (bad >= 0) wrong.order.push(`${where}: "${his[bad].text.slice(0, 60)}" stands in group ${his[bad].group}, it belongs to ${mine.get(his[bad].guid)}`);
    // The app also knows a word that begins inside another one (MacBook), and one with a sign in it (wi-fi). But what has not even the letters may not stand among the first three groups.
    const other = rows.find((r) => r.group < 3 && !mine.has(r.guid) && !typed.every((w) => plain(r.text).replace(/[^\p{L}\p{N}]/gu, "").includes(w)));
    if (other) wrong.order.push(`${where}: "${other.text.slice(0, 60)}" does not say it`);
  };
  const next = (search) => {
    const typed = search.split(" "), mine = new Map(texts.map((d) => [d.guid, groupOf(d.words, typed)]).filter(([, group]) => group >= 0)), chats = new Map();
    for (const guid of mine.keys()) { const { chat } = byId.get(guid); chats.set(chat, [...(chats.get(chat) ?? []), guid]); }
    const best = Math.min(...mine.values()); // the first group that has a text in any chat: only its texts are counted
    T.type(search);
    compare(T.found("messages"), mine, typed, search);
    const row = () => [...document.querySelectorAll("#where .spot[data-in]")], there = new Set(row().map((b) => b.dataset.in)), lost = [...chats.keys()].filter((name) => !there.has(name));
    if (lost.length) wrong.row.push(`${search}: ${lost.length} of ${chats.size} chats, as "${lost[0]}"`);
    const some = [...chats].filter(([name]) => there.has(name)).sort(([, a], [, b]) => b.length - a.length);
    for (const [name, said] of new Set([some[0], some[random(some.length || 1)]].filter(Boolean))) { // the chat with the most of them, and any other one
      const pill = () => row().find((b) => b.dataset.in === name), press = () => pill()?.click(), beside = pill().querySelector("em")?.textContent.replace(/,/g, ""), where = `${search}, in ${name}`, its = new Map(said.map((guid) => [guid, mine.get(guid)]));
      press();
      compare(T.found("messages"), its, typed, where);
      const number = [...list.querySelectorAll(".kind small")].map((s) => s.textContent.replace(/,/g, "")).find((s) => /^\d+$/.test(s));
      const first = Math.min(...its.values()), top = [...its.values()].filter((group) => group === first).length; // the heading stands above the first group that has a text, and "Similar" above the rest
      const counted = first === best && first < 3 ? top : 0; // so many has the first group in this chat. None: it has only "cards", and "car" stands in another chat
      if (Number(number ?? 0) !== (counted > 5 ? counted : 0)) wrong.scroll.push(`${where}: the heading says ${number}, and there are ${counted}`);
      if (Number(beside ?? 0) !== counted) wrong.scroll.push(`${where}: the row of chats says ${beside}, and after a click the first heading stands above ${counted}`);
      const more = list.querySelector("[data-act=more]");
      if (more) { count.buttons++; more.click(); }
      for (let before = -1, now; (now = list.querySelectorAll(".hit").length) !== before; before = now) { list.scrollTop = list.scrollHeight; list.dispatchEvent(new Event("scroll")); }
      const rows = T.rows(), drawn = [...list.querySelectorAll(".hit")].map((el) => rows[el.dataset.i]), his = drawn.filter((r) => its.has(r.guid)).length;
      if (his !== its.size) wrong.scroll.push(`${where}: ${his} rows to scroll, and there are ${its.size}`);
      count.chats++; count.rows += his;
      press();
    }
  };
  /** Those that find nothing right stay for the next time: the related words of macOS come a moment after the first one. */
  const ask = () => {
    asked = asked.filter(([, , search, field, want]) => {
      const says = field === "chat" || field === "text" ? (r) => r[field].includes(want) : (r) => want.split(" ").every((w) => new RegExp(`(?<![a-z0-9])${w}`).test(r.text.toLowerCase().replace(/['\u2019]/g, "")));
      T.type(search);
      return !T.results().some(says);
    });
    wrong.found = asked.map(([, kind, search]) => `${kind}: ${search}`);
  };
  const left = [...searches];
  return { count, wrong, ask, next: (n) => left.splice(0, n).forEach(next) };
};
