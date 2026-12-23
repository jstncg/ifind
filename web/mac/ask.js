// Ask: the other half of the switch under the field. A question instead of words; the answer stands on real texts, which show as Messages shows them.
// A bubble always holds a real text from the database. The words of the model never stand in one.
import { plan, follow, gather, answer, caller, scrub, tellsSecret, READS } from "./ask-core.js";

export function startAsk(app) {
  if (!window.__model) return { placeholder: () => null, unasked: () => false }; // the app without Ask: no switch, and the search is as it was
  const { input, post, esc, first } = app;
  const mode = document.createElement("nav"), page = document.createElement("main");
  mode.id = "mode"; mode.className = "mode"; mode.setAttribute("aria-label", "Search or ask");
  mode.innerHTML = `<button data-mode="search" aria-pressed="true" tabindex="-1">Search</button><button data-mode="ask" aria-pressed="false" tabindex="-1">Ask <small>Beta</small></button>`;
  page.id = "ask"; page.className = "ask"; page.setAttribute("aria-live", "polite");
  document.querySelector(".bar").before(mode);
  document.querySelector(".clear").insertAdjacentHTML("afterend", `<button class="send" title="Ask" aria-label="Ask" tabindex="-1"><i></i></button>`); // while a question is typed and not asked: in Search each letter finds, here return does
  document.querySelector("#list").after(page);

  let on = false, view = "home";       // home, answer
  let now = null, talked = [];         // the question on the screen, see ask(), and the talk that it ends: the first one stands in the field, each other one was asked under the answer before it
  let recent = [], shownRest = false, shown = [], chosen = null, spot = -1, asking = 0, fresh = false; // chosen: a text, and spot where it stands in `shown`, because two answers of a talk can show the same one. fresh: this question was not drawn yet
  let link = { company: null };        // what is connected: { company, how: "plan" or "key", last: the last four of the key, model, models, first: the plan is new }. The app says so, and never more of a key
  let joined = false;                  // it was connected just now, or OpenAI's note about the plan was not seen yet, and nothing asked since
  const tell = (what, more = {}) => post({ kind: "ask", do: what, ...more });

  // ---------- the model ----------

  const waiting = new Map(); // id -> { piece, done, failed }
  let nextID = 0, fake = null; // fake: tests put their own model here
  const ready = () => !!fake || !!link.company, waits = () => now && !now.done && !now.busy && !now.looking && ready(); // waits: its texts are found, and nobody reads them yet
  window.__ask = {
    state(s) {
      const who = () => [link.company, link.how, link.last].join(), was = who();
      link = s; joined ||= !!s.first;
      if (who() !== was) { card = {}; if (view === "connect") view = now ? "answer" : "home"; if (now?.why && link.company) Object.assign(now, { why: "", final: false, done: false }); } // a question that failed is asked once more
      goOn();
    },
    recent(list) { recent = list; if (on && view === "home") draw(); },
    piece(id, all) { waiting.get(id)?.piece?.(all); }, // all that it wrote so far
    done(id, all) { waiting.get(id)?.done(all); waiting.delete(id); },
    failed(id, why, final, much, sent) { waiting.get(id)?.failed(Object.assign(new Error(why), { final, much, sent })); waiting.delete(id); }, // final: a second try would give the same. much: these were too many texts, and this share of them may go. sent: the texts went out all the same
  };
  /** Sends one request and gives back the whole reply. `piece` gets all of it so far, each time something comes. */
  function send(req, piece) {
    const id = ++nextID;
    return new Promise((done, failed) => {
      waiting.set(id, { piece, done, failed });
      if (fake) return void Promise.resolve(fake(req, piece)).then(done, failed);
      tell("ask", { id, system: req.system, prompt: req.prompt, schema: req.schema, most: req.most });
    });
  }
  function stop() { asking++; if (waiting.size) tell("stop"); waiting.clear(); }

  // ---------- the connection ----------

  // Nothing is connected at the start. One continues with the ChatGPT plan that one has, or with a key of nearly any company. A key never comes into this page: the app lays its own password field
  // over .slot (Keys.swift), and tells only if something is typed, of which company it surely is, and in the end the last four characters.
  const COMPANIES = { chatgpt: { name: "ChatGPT", maker: "OpenAI" }, claude: { name: "Claude", maker: "Anthropic" }, gemini: { name: "Gemini", maker: "Google" }, openrouter: { name: "OpenRouter", maker: "OpenRouter" },
    grok: { name: "Grok", maker: "xAI" }, groq: { name: "Groq", maker: "Groq" }, deepseek: { name: "DeepSeek", maker: "DeepSeek" }, mistral: { name: "Mistral", maker: "Mistral" } };
  let card = {}, laid = "{}"; // card: { own, company, unknown, filled, busy, why }. unknown: the key does not say whose it is. laid: where the field of the app lies
  Object.assign(window.__ask, {
    go: connect, // return, in the field of the app
    escape() { if (card.busy) tell("cancel"); card = {}; draw(); input.focus(); },
    typed({ filled, company }) { const was = card.company, asks = card.unknown; card.filled = filled; card.why = ""; card.company = company ?? (filled && card.picked ? card.company : null); card.unknown = filled && !company; if (card.company !== was || card.unknown !== asks) draw(); else { page.querySelector(".go")?.toggleAttribute("disabled", !ready2()); page.querySelector(".wrong")?.remove(); } },
    back() { if (card.busy !== "plan") return; card.busy = "back"; set(true); draw(); }, // the browser has answered, and the app is in front again
    connected({ ok, why }) { card.busy = ""; card.why = ok ? "" : why; if (ok) { card = {}; joined = true; } draw(); if (ok && on) input.focus(); },
  });
  const goOn = () => { if (on && view === "answer" && waits()) read(now); else draw(); }; // a question waited for the connection
  const ready2 = () => card.filled && !!card.company && !card.busy;
  function connect() { if (!ready2()) return; card.busy = "key"; card.why = ""; draw(); tell("connect", { company: card.company }); }
  /** Tells the app where its field belongs, each time that this changes. No place: it goes, and forgets what was typed. */
  function lay() {
    const r = on && page.querySelector(".slot")?.getBoundingClientRect(), box = page.getBoundingClientRect(), at = r ? { company: card.company, x: r.x, y: r.y, w: r.width, h: r.height, away: r.top < box.top || r.bottom > box.bottom } : {}, now = JSON.stringify(at);
    if (now !== laid) { laid = now; if (!r) card.filled = false; tell("field", at); }
  }
  addEventListener("resize", () => lay()); page.addEventListener("scroll", () => lay());
  function cardHTML() {
    const fine = (maker) => `<p class="fine">When you ask, the texts it needs go to ${maker}, with names. That can be hundreds or more. Search never sends anything.</p>`;
    if (card.busy === "plan") return `<section class="join"><h1>Sign in with your browser</h1><p>ChatGPT is open there. iFind comes back by itself.</p><button class="big" data-do="plan" tabindex="-1">Open It Again</button><button class="link" data-do="cancel" tabindex="-1">Cancel</button></section>`;
    if (card.busy === "back") return `<section class="join"><h1>Connecting…</h1></section>`;
    const { company, how, last, model, models = [] } = link, plan = how === "plan", known = card.filled && COMPANIES[card.company], wrong = card.why ? `<p class="wrong">${esc(card.why)}</p>` : "";
    const own = card.own && `<div class="own"><div class="line2"><div class="slot"></div><button class="go" data-do="connect" tabindex="-1"${ready2() ? "" : " disabled"}>${card.busy ? "Checking…" : "Connect"}</button></div>
      ${wrong || (card.unknown ? `<p>Which company is this key from?</p><div class="who3">${Object.entries(COMPANIES).map(([id, c]) => `<button data-company="${id}" aria-pressed="${id === card.company}" tabindex="-1">${c.name}</button>`).join("")}</div>` : known ? `<p>This is a key for ${known.name}.</p>` : "")}<p class="safe"><i class="lock"></i>Encrypted in this Mac’s keychain.</p></div>`;
    const linked = company && `<div class="linked"><b>${COMPANIES[company].name}</b><span>${plan ? "Using ChatGPT plan" : `Key ending in ${esc(last)}`}</span><button data-do="part" tabindex="-1">${plan ? "Sign Out" : "Remove"}</button></div>
      ${models.length > 1 ? `<label class="model">Model<select tabindex="-1">${models.map((m) => `<option value="${esc(m.id)}"${m.id === model ? " selected" : ""}>${esc(m.name)}</option>`).join("")}</select></label>` : ""}`;
    return `<section class="join">${linked || `<h1>Talk with your messages using AI</h1>`}
      ${plan ? "" : `<button class="big chatgpt" data-do="plan" data-oai-siwc-button tabindex="-1"><i></i>Continue with ChatGPT</button><p class="under">Uses your ChatGPT plan</p>`}${own ? "" : wrong}
      ${own || `<button class="link" data-do="own" tabindex="-1">or use your own key</button>`}${fine(known?.maker ?? (company ? COMPANIES[company].maker : "OpenAI, or to the company of your key"))}${company ? `<button class="big done" data-do="back" tabindex="-1">Done</button>` : ""}</section>`;
  }
  /** Who answers, below the questions and the answers. OpenAI wants the plan to be named there, with the way to its limits. */
  const byHTML = () => (link.company ? `<p class="by"><span>${link.how === "plan" ? "Using ChatGPT plan" : COMPANIES[link.company].name}</span>${link.how === "plan" ? `<button data-do="usage" tabindex="-1">Manage usage</button>` : ""}<button data-do="change" tabindex="-1">Change</button></p>` : "");

  // ---------- a question ----------

  const near = (phrase, n = 5000) => Promise.race([nearest(phrase, n), new Promise((go) => setTimeout(go, 4000, []))]); // right after an install the meaning can take long, and a round must not wait for it
  const nearest = async (phrase, n) => { try { return await (await fetch(`ifind://app/api/meaning?n=${n}&q=${encodeURIComponent(phrase)}`)).json(); } catch { return []; } };

  const below = (q) => [...q.docs, ...q.topics.flatMap((t) => t.docs)]; // the texts that its answer stands on
  /** after: the question that this one goes on from, and then it knows its answer. Only the line under an answer does that; the field at the top always starts anew, as in Search. */
  async function ask(question, after = null) {
    question = question.trim();
    if (!question || (now?.busy && now.question === question)) return; // Enter twice is one question
    if (/^(?!\w+:\/\/)[!-~]{20,}$/.test(question)) { app.clear(); home(); card = { own: true }; view = "connect"; draw(); return; } // one long word of plain letters is no question (Japanese has no spaces either): somebody pasted a key here, and it stays out of the last questions
    stop(); joined = false;
    const mine = asking, began = performance.now();
    const start = () => ({ index: app.index, plan: follow(plan(app.index, question, { filter: app.filter(), call: caller(app.index, first) }), after?.plan) }), wait = (ms, x) => new Promise((go) => setTimeout(go, ms, x)); // the question keeps this index, also when the page gets a new one
    now = { question, ...start(), before: after && below(after), chat: after ? [...after.chat, { asked: after.question, answered: [after.answer, ...after.topics.map((t) => `${t.title}: ${t.text}`)].filter(Boolean).join(" "), docs: below(after) }].slice(-3) : [], lists: [], found: [], clear: [], picked: [], docs: [], topics: [], answer: "", all: 0, sent: 0, looking: true, busy: false, done: false, why: "", times: {}, began };
    talked = after ? [...talked.slice(0, talked.indexOf(after) + 1), now] : [now]; onward.value = ""; going = false;
    view = "answer"; shownRest = false; chosen = null; fresh = true;
    app.redraw();
    if (app.older()) { // only the newest texts are in yet, and an answer from them would miss the others
      draw();
      while (app.older()) { await wait(100); if (mine !== asking) return; }
      Object.assign(now, start()); app.redraw();
    }
    const { index, plan: p } = now, { most, letters } = READS[p.shape], wide = p.shape === "one" ? { ...p, range: null } : p, size = p.shape === "one" ? { most, letters } : { most };
    const take = (g) => Object.assign(now, { found: g.found, clear: g.clear, picked: g.picked, all: g.all });
    if (p.about) {
      // By words and by meaning, drawn once. The meaning can take long right after an install: then the texts found by their words show after 0.12 seconds, and after 2.5 they go on alone.
      const meaning = Promise.race([Promise.all([p.about, p.what].filter((x, i, a) => a.indexOf(x) === i).map((x) => near(x))), wait(2500, [])]);
      let lists = await Promise.race([meaning, wait(120)]);
      if (mine !== asking) return;
      if (!lists) { take(gather(index, wide, [], size)); draw(); lists = await meaning; if (mine !== asking) return; }
      take(gather(index, wide, lists, size)); now.lists = lists;
    } else take(gather(index, wide, [], size)); // for an open question the time it names comes first (inMind), and nothing else is left out: "what should i get mom for christmas" is not about last christmas
    now.looking = false; now.done = p.shape === "one" ? !index.size : !now.picked.length; // nothing to read
    draw();
    now.times.found = Math.round(performance.now() - began);
    if (!after && !tellsSecret(question)) { recent = [question, ...recent.filter((x) => x.toLowerCase() !== question.toLowerCase())].slice(0, 5); tell("recent", { list: recent }); }
    if (!now.done && ready()) await read(now);
  }

  /** The model reads the texts (ask-core.js), unless another question came in the meantime. */
  const rooms = {}; // how many letters a model took at once, when it was not all
  async function read(q) {
    const mine = asking, { index } = q, alive = () => mine === asking, who = `${link.company} ${link.model}`;
    q.who = COMPANIES[link.company]?.name ?? "The model";
    const did = await answer(q, { index, send, near, draw, alive, room: rooms[who] });
    if (did && (!q.why || link.how === "key")) rooms[who] = did; // a plan has no limit for a minute: there it was a fault that goes by
    if (!alive()) return;
    if (talked.length > 1 && goesOn()) { going = true; draw(); onward.focus({ preventScroll: true }); reach(); } // a talk goes on where it is
    else if (document.activeElement === input && input.value.trim() === q.question) input.select(); // the next question takes its place
  }

  /** When the lower edge only just cuts the field to go on, it comes into sight. When it is far below, the answer stays where one reads it. */
  function reach() { const over = onward.getBoundingClientRect().bottom + 10 - page.getBoundingClientRect().bottom; if (over > 0 && over < 50) page.scrollTop += over; }

  // ---------- drawing ----------

  const plural = (n, one, many = `${one}s`) => `${n.toLocaleString()} ${n === 1 ? one : many}`;

  /** Real texts, in the bubbles of the search (mac.js). "found": not read yet. "joined": texts of one talk and one day stand together under one name and day, as in Messages. */
  function talk(docs, kind = "") {
    const day = (d) => new Date(d.t).toDateString(), says = (a, b) => a?.chat === b.chat && day(a) === day(b) && (b.me || !b.group || (!a.me && a.sender === b.sender)); // the line above a says it for b too
    return `<div class="talk plain ${kind}">${docs.map((doc, i) => {
      const hit = app.bubble({ kind: "messages", doc }, i, `a${shown.push(doc) - 1}`);
      return kind === "joined" && says(docs[i - 1], doc) ? hit.replace('class="hit', 'class="hit same') : hit;
    }).join("")}</div>`;
  }
  /** "friday lol" says little alone: before a short proof stands the text it answers. */
  function withBefore(docs) {
    const out = new Set();
    for (const d of [...docs].sort((a, b) => a.t - b.t)) {
      const last = now.index.context(d.guid, 1, 0)[0];
      if (last && last !== d && last.me !== d.me && d.words.length < 9 && d.t - last.t < 1200000) out.add(last);
      out.add(d);
    }
    return [...out];
  }

  const reads = (q) => q.busy || !q.done; // also while the model is still being put in its place
  function line(q) { // how many texts it read, and where. It stands there from the start, and only its words change
    const n = q.picked.length, of = q.plan.shape === "talk" && q.all > n ? ` of ${q.all.toLocaleString()}` : "";
    const who = q.who ?? COMPANIES[link.company]?.name ?? "The model", wants = (q.looks ?? []).map((l) => scrub([l.words && `“${l.words}”`, l.with && `texts with ${first(l.with)}`].filter(Boolean).join(" in ") || "older texts", 60)).join(", ");
    const says = wants && !q.done ? `${who} looks for ${wants}…` : q.done ? `${plural(q.sent, "text")}${of} went to ${who}` : !q.busy ? "Looking for texts on this Mac…" : `${who} reads ${plural(n, "text")}${of}…`;
    return q.done && !q.sent ? "" : `<div class="read${q.done ? "" : " busy"}"><span>${esc(says)}</span></div>`;
  }
  /** What it read and did not use, the best first: so one can see what it left out. */
  const left = (q, used) => {
    if (!q.done || !q.sent) return [];
    const read = new Set(q.picked), shows = new Set(used);
    return q.found.filter((d) => read.has(d) && !shows.has(d));
  };
  const more = (rest, kind) => (rest.length ? `<button class="rest" data-do="rest" tabindex="-1" aria-expanded="${shownRest}">${shownRest ? `Hide ${kind}Texts` : `Show ${rest.length.toLocaleString()} ${kind}Text${rest.length === 1 ? "" : "s"}`}</button>` : "");

  // Going on has a place of its own, right under the answer and its texts: a quiet line, which becomes a field in the same box.
  const onward = Object.assign(document.createElement("input"), { id: "more", type: "text", placeholder: "Ask a follow-up", autocomplete: "off", spellcheck: false, tabIndex: -1 }); onward.ariaLabel = "Ask a follow-up";
  let going = false; // it is a field now
  const goesOn = () => view === "answer" && now?.done && !now.why && !now.secret && !!(now.answer || now.docs.length || now.topics.length) && ready();
  const nextHTML = () => (goesOn() ? `<div class="next${going ? " open" : ""}">${going ? "" : `<button data-do="next" tabindex="-1">Ask a follow-up</button>`}</div>` : "");
  /** My question in a talk, as a bubble of mine. It has no day and no name, because it is no text. */
  const askedHTML = (q) => `<div class="asked mine"><div class="bubble"><p>${esc(q.question)}</p></div></div>`;
  /** What was said before in this talk. It stays as it was. */
  const pastHTML = () => (talked.length > 1 ? `<section class="past">${talked.slice(0, -1).map((q, i) => `${i ? askedHTML(q) : ""}${answerHTML(q, true)}`).join("")}</section>${askedHTML(now)}` : "");
  function answerHTML(q, old = false) { // old: a later question stands below it
    const shape = q.shape ?? q.plan.shape;
    if (!q.found.length && !q.docs.length && !q.sent && !q.busy && !q.why) return !q.done ? line(q) : `<div class="empty"><b>Nothing found</b>${q.plan.people.length ? `No text ${q.plan.range ? "from that time " : ""}with ${esc(q.plan.people.map(first).slice(0, 2).join(" or "))} fits this question.` : `No text fits this question. Try a name or a time.`}</div>`;
    const heading = (says) => `<div class="head"><span>${says}</span></div>`;
    if (q.done && q.nothing) return `<div class="empty"><b>I did not find it</b>${esc(q.answer || "Your texts do not say it.")}</div>${line(q)}${q.docs.length ? `${heading("Nearest texts")}${talk(q.docs)}` : ""}`;
    let head = "", texts = "", used = [];
    if (shape === "every" && (q.docs.length || q.done)) {
      used = q.docs;
      const n = q.docs.length;
      head = n ? `${q.answer ? `<p class="answer">${old ? esc(q.answer) : ""}</p>` : `<h1>${n > 1 ? "These fit" : "This fits"} best${q.busy ? " so far" : ""}</h1>`}<p class="sub">Some can be missing, and some can be wrong.</p>` : ""; // no count: it would say that these are all
      texts = talk(used);
    } else if (shape === "one" && q.docs.length) {
      used = q.docs;
      head = q.answer ? `<p class="answer">${old ? esc(q.answer) : ""}</p>` : ""; // say() writes the words
      texts = talk(withBefore(used), "joined");
    } else if (shape === "talk" && q.topics.length) {
      used = q.topics.flatMap((t) => t.docs);
      head = q.answer ? `<p class="answer">${old ? esc(q.answer) : ""}</p>` : "";
      texts = q.topics.map((t) => `<section class="topic"><h2>${esc(t.title)}</h2><p>${esc(t.text)}</p>${talk([...t.docs].sort((a, b) => a.t - b.t), "joined")}</section>`).join("");
    }
    const rest = old ? [] : left(q, used), others = shownRest ? talk(rest) : "";
    if (q.done && !used.length && !q.why && q.sent) return `<div class="empty"><b>${shape === "one" ? "I did not find it" : "Nothing found"}</b>${q.who} read ${plural(q.read, "text")}, and none of them ${shape === "one" ? "answers" : "shows"} this.</div>${shape === "talk" ? "" : `${heading("Nearest texts")}${talk(rest.slice(0, 5), "found")}`}`;
    if (q.secret) return `<p class="quiet">Nothing was sent, because this is about a code or a password. These texts fit best:</p>${talk(q.found.slice(0, 5), "found")}`;
    const quiet = (says) => `<p class="quiet">${esc(says)}${q.final ? "" : ` <button class="link" data-do="again" tabindex="-1">Try Again</button>`}</p>`;
    if (used.length) return `${head}${line(q)}${q.done && q.why ? quiet("It stopped before the end, so some can be missing.") : ""}${texts}${more(rest, "Other ")}${others}`;
    // The found texts show at once, the answer follows. While the model reads them they are pale: they are not the answer yet.
    const found = shape === "talk" ? [...q.picked].reverse() : q.found;
    if (reads(q)) return `${line(q)}${talk((shape === "one" ? q.clear.slice(0, 5) : found.slice(0, 12)), "found")}`; // of an open question only those that say something of it
    return `${line(q)}${quiet(q.why || "The model gave no answer.")}${q.clear.length ? `${heading("Found texts")}${talk(q.clear.slice(0, 5), "found")}` : ""}`;
  }

  const PLAN = "Your questions use your ChatGPT plan."; // OpenAI wants this once, after the first sign-in
  /** Nothing asked yet: the questions from before. The first time some to try, about one's own people. */
  function homeHTML() {
    const [one, two] = app.friends().map(first), tries = [one && `How are things between ${one} and me?`, two && `What is going on with ${two} lately?`, "What did I promise this week?", !two && "Who is waiting for an answer from me?"].filter(Boolean).slice(0, 3);
    return `${joined ? `<div class="yes"><i></i><b>Connected</b><p>${link.how === "plan" ? PLAN : `${COMPANIES[link.company]?.name ?? "The model"} answers your questions.`}</p></div>` : ""}${joined || !recent.length ? `<div class="tries">${tries.map((text) => `<button data-do="try" tabindex="-1">${esc(text)}</button>`).join("")}</div>` : ""}${
      recent.length ? `<div class="head"><span>Recent questions</span><button data-do="forget" tabindex="-1">Clear</button></div>${recent.map((text, i) => app.recent({ text }, `q${i}`)).join("")}` : ""}`;
  }

  let html = null; // null: nobody saw what stands there, so nothing glides
  function draw() {
    if (!on) return;
    const before = shown;
    shown = [];
    const next = !ready() || view === "connect" || card.busy === "back" ? cardHTML() : `${view === "answer" && now ? `${joined && link.how === "plan" ? `<p class="usesplan"><i></i>Connected. ${PLAN}</p>` : ""}${pastHTML()}${answerHTML(now)}${nextHTML()}` : homeHTML()}${now?.busy && view === "answer" ? "" : byHTML()}`;
    if (next === html) return write();
    const was = html != null && parts(before), old = was && !app.still() && page.cloneNode(true), top = page.scrollTop, words = fresh ? "" : page.querySelector(":scope > .answer")?.textContent, typing = document.activeElement === onward;
    page.innerHTML = html = next;
    if (link.first && page.querySelector(".yes, .usesplan")) { link.first = false; tell("seen"); }
    if (going) { page.querySelector(".next")?.append(onward); if (typing) onward.focus({ preventScroll: true }); }
    say(words);
    app.hug(0, page); makeRoom();
    mark();
    page.scrollTop = !fresh ? top : view === "answer" && talked.length > 1 ? page.querySelector(":scope > .asked").offsetTop - 10 : 0;
    const anew = fresh; fresh = false;
    if (was) change(was, old, top, anew);
    app.feel(); lay(); if (page.querySelector(".slot")) setTimeout(lay, 400); // once more when nothing glides any longer
  }
  /** Room below a follow-up, so that it stands at the top from the moment it is asked, and its answer grows under it. */
  function makeRoom() {
    const asked = view === "answer" && page.querySelector(":scope > .asked"), last = page.lastElementChild;
    page.style.paddingBottom = asked ? `${Math.max(14, page.clientHeight - (last.offsetTop + last.offsetHeight - asked.offsetTop + 10))}px` : "";
  }
  const place = (el) => el.getBoundingClientRect().top, PARTS = ":scope > :not(.talk, .topic), .topic > :not(.talk), [data-i^=a]";
  /** What stands on the page, and where: a text by itself, a line that is there once by its class, any other by its words. */
  const parts = (texts) => new Map([...page.querySelectorAll(PARTS)].map((el, i) => el.parentElement.closest(".past") ? [i, null] : [/^a/.test(el.dataset.i ?? "") ? texts[el.dataset.i.slice(1)] : el.matches("h1") ? "h1" : el.matches(":not(.row, .head)") && el.classList[0] || el.textContent, { el, i, y: place(el), pale: getComputedStyle(el).opacity }]).filter(([, part]) => part));
  /** The found texts become the answer: one that stays glides to its new place, a new one comes softly, and what is gone fades first. So one sees which of them the answer stands on. */
  function change(was, old, top, anew) { // anew: another question
    const is = parts(shown);
    // Somebody who reads further down keeps their place, also when a list grows above it.
    const held = !anew && page.scrollTop > 0 && [...was].find(([key, { y }]) => y >= place(page) && is.has(key));
    if (held) { const by = is.get(held[0]).y - held[1].y; page.scrollTop += by; for (const part of is.values()) part.y = place(part.el); }
    if (!old) return; // no motion
    for (const [key, { el, y, pale }] of is) {
      const before = was.get(key);
      if (y > innerHeight && !(before?.y < innerHeight)) continue;
      if (!before) app.move(el, [{ opacity: 0 }, {}], 220, undefined, 80);
      else if (before.y !== y || before.pale !== pale) app.move(el, [{ transform: `translateY(${before.y - y}px)`, opacity: before.pale }, {}], 220);
    }
    if ([...was.keys()].every((key) => is.has(key))) return;
    const gone = old.querySelectorAll(PARTS);
    for (const [key, { i }] of was) if (is.has(key)) gone[i].style.visibility = "hidden";
    old.removeAttribute("id"); old.inert = true; old.ariaHidden = "true";
    page.after(old);
    old.scrollTop = top;
    app.move(old, [{}, { opacity: 0 }], 120);
    setTimeout(() => old.remove(), 110);
  }
  /** The words of an answer, each softly after the one before. old: what stood there when the page was drawn anew. */
  function say(old) {
    const p = page.querySelector(":scope > .answer"), text = now?.answer ?? "";
    if (!p) return;
    if (old && text.startsWith(old)) p.textContent = old;
    if (p.textContent === text) return;
    if (!text.startsWith(p.textContent)) p.textContent = "";
    p.insertAdjacentHTML("beforeend", `<span>${esc(text.slice(p.textContent.length))}</span>`);
    app.move(p.lastElementChild, [{ opacity: 0 }, {}], 220);
  }
  /** Only the words are new. When they take another line, what stands below makes room. */
  function write() {
    const p = page.querySelector(":scope > .answer"), high = p?.offsetHeight, below = p ? [...page.children].slice([...page.children].indexOf(p) + 1) : [], ys = below.map(place);
    say();
    if (p?.offsetHeight !== high) below.forEach((el, i) => { for (const a of el.getAnimations()) a.cancel(); app.move(el, [{ transform: `translateY(${ys[i] - place(el)}px)` }, {}], 220); });
  }

  /** The other half of the switch. Each half starts empty, with the cursor in the field: no word, no person, no list and no answer comes along, and on the way back nothing is there again. */
  let faded = 0;
  function set(to) {
    if (on === to) return;
    on = to;
    document.body.classList.add("fading"); clearTimeout(faded); faded = setTimeout(() => document.body.classList.remove("fading"), 260);
    document.body.classList.toggle("asking", on);
    for (const b of mode.children) b.setAttribute("aria-pressed", String((b.dataset.mode === "ask") === on));
    const [left, right] = mode.children, by = (on ? -1 : 1) * (right.offsetLeft - left.offsetLeft);
    app.move(on ? right : left, [{ transform: `translateX(${by}px)` }, {}], 220, "::before"); // the gray half slides
    stop(); now = chosen = html = null; talked = []; going = false; view = "home"; joined = !!link.first;
    if (!card.busy) card = {}; // a sign-in in the browser goes on
    app.clear();
    if (on) draw(); else lay();
  }

  // ---------- from Search ----------

  // Search finds texts, and a whole sentence is more often a question. So the search shows a way into Ask with the words that stand in its field. Nothing is asked before somebody takes it.
  const SENTENCE = /(?<![\p{L}'’])(?:i|you|u|he|she|we|they|it|is|are|am|was|were|do|does|did|has|have|had|will|would|can|could|should|what|when|where|who|whose|why|how|which|tell|said|says|told|asked)(?![\p{L}])/iu;
  const THING = /^["“„«]|(?:^|\s)(?:from|with|in|has|after|before):\S|^(?:(?:all|the|my|our|any|every|some|find|show|me|last|latest|newest)\s+)*(?:photos?|pics?|pictures?|images?|screenshots?|videos?|links?|files?|documents?|docs?|pdfs?|locations?|address(?:es)?|numbers?|codes?|passwords?|messages?|texts?|voice (?:memos?|messages?))(?!\p{L})/iu;
  /** The words, when they are a question: with a "?", or four words and more that make a sentence. "" for a name, a time or a thing ("photos from maya last week"), and under Links, Photos and the other filters, because the search answers that. */
  function offer(text) {
    text = text.trim().replace(/\s+/g, " ");
    const words = text.split(" ").length, asks = /[?？؟]/.test(text) && (words > 1 || /[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]{4}/.test(text)); // Japanese and Chinese have no spaces
    return !on && app.tab() === "all" && !app.filter() && !THING.test(text) && (asks || (words > 3 && SENTENCE.test(text))) ? text : "";
  }
  /** Into Ask with these words, and they are asked at once. When nothing is connected yet, the question waits for the sign-in. */
  function carry(text) { const note = link.first; set(true); html = null; input.value = text; ask(text); if (note) { joined = true; draw(); } input.focus(); } // the note about the plan stood on the first page, which nobody saw

  // ---------- clicks and keys ----------

  mode.addEventListener("click", (e) => { const b = e.target.closest("[data-mode]"); if (b) set(b.dataset.mode === "ask"); });
  document.querySelector(".send").addEventListener("click", () => { ask(input.value); input.focus(); });
  const go = (text) => { input.value = text; ask(text); input.focus(); };
  const home = () => { stop(); now = chosen = null; talked = []; going = false; view = "home"; fresh = true; draw(); };
  page.addEventListener("click", (e) => {
    const at = (s) => e.target.closest(s), text = at("[data-i^=a]"), row = at("[data-i^=q]"), what = at("[data-do]")?.dataset.do;
    if (at("[data-act=drop]")) { // the x of a recent question; the search has its own
      e.stopPropagation();
      recent = recent.filter((q) => q !== row.querySelector(".who").textContent); tell("recent", { list: recent });
      row.classList.add("gone"); html = ""; input.focus();
    }
    else if (text) { choose(Number(text.dataset.i.slice(1))); app.openText(chosen); }
    else if (row) go(row.querySelector(".who").textContent);
    else if (at("[data-company]")) { card.company = at("[data-company]").dataset.company; card.picked = true; draw(); }
    else if (what === "plan") { card = { busy: "plan" }; draw(); tell("plan"); }
    else if (what === "cancel") { card = {}; tell("cancel"); draw(); }
    else if (what === "own") { card.own = true; draw(); }
    else if (what === "connect") connect();
    else if (what === "usage") app.openWeb("https://chatgpt.com/settings/usage");
    else if (what === "part") tell("part");
    else if (what === "change") { card = {}; view = "connect"; tell("look"); draw(); } // the app looks for new models
    else if (what === "try") go(at("[data-do]").textContent);
    else if (what === "back") { card = {}; view = now ? "answer" : "home"; draw(); }
    else if (what === "rest") { shownRest = !shownRest; draw(); }
    else if (what === "again") ask(now.question, talked.at(-2));
    else if (what === "next") { going = true; draw(); onward.focus({ preventScroll: true }); }
    else if (what === "forget") { recent = []; tell("recent", { list: [] }); draw(); }
  });
  page.addEventListener("change", (e) => { if (e.target.matches(".model select")) tell("model", { model: e.target.value }); });
  document.addEventListener("mousedown", (e) => { if (e.target.closest(".mode, .ask button, .ask [data-i], .ask .row")) e.preventDefault(); }); // the field keeps the keyboard
  document.querySelector(".clear").addEventListener("click", () => { if (on) home(); });
  const choose = (i) => { chosen = shown[i]; spot = i; mark(); };
  function mark(i = chosen && shown[spot] !== chosen ? (spot = shown.indexOf(chosen)) : chosen ? spot : -1) { for (const el of page.querySelectorAll("[data-i^=a]")) el.classList.toggle("sel", el.dataset.i === `a${i}`); }
  // A press marks the text at once, as in the search. Let go somewhere else, and what was chosen before is marked again.
  page.addEventListener("mousedown", (e) => { const el = !e.button && !e.ctrlKey && e.target.closest("[data-i^=a]"); if (el) mark(Number(el.dataset.i.slice(1))); });
  addEventListener("mouseup", () => setTimeout(() => mark()), true);
  // Before the keys of the search, which are on the document: in Ask, Enter asks, and no hidden list may act.
  addEventListener("keydown", (e) => {
    if (e.isComposing || e.keyCode === 229) return;
    const cmd = e.metaKey || e.ctrlKey, take = () => { e.preventDefault(); e.stopImmediatePropagation(); };
    if (cmd && e.key === "j") { take(); set(!on); return; }
    if (!on) { const text = e.key === "Enter" && e.altKey && !cmd && offer(input.value); if (text) { take(); carry(text); } return; }
    if (document.activeElement === onward) { // it types like any field
      if (e.key === "Enter") { take(); if (onward.value.trim()) ask(onward.value, now); }
      else if (e.key === "Escape") { take(); onward.value = ""; going = false; draw(); input.focus(); }
      else if (cmd && /^[kf]$/.test(e.key)) { take(); input.focus(); input.select(); }
      else e.stopImmediatePropagation();
      return;
    }
    if (cmd && /^[kf]$/.test(e.key)) { take(); input.focus(); input.select(); return; } // in the search ⌘F picks a chat
    if (e.key === "Enter") { take(); const text = input.value.trim(); if (chosen && shown.includes(chosen) && text === talked[0]?.question) app.openText(chosen); else if (text) ask(text); }
    else if (e.key === "Escape") { take(); if ((card.own || card.busy) && page.querySelector(".join")) window.__ask.escape(); else if (input.value || now) { app.clear(); home(); } else post({ kind: "hide" }); }
    else if (e.key === "ArrowDown" || e.key === "ArrowUp") { take(); if (shown.length) { choose(Math.min(shown.length - 1, Math.max(0, (chosen ? spot : -1) + (e.key === "ArrowDown" ? 1 : -1)))); page.querySelector(".sel")?.scrollIntoView({ block: "nearest" }); } }
    else if (cmd && e.key === "c" && chosen && input.selectionStart === input.selectionEnd && getSelection().isCollapsed) { take(); post({ kind: "copy", text: chosen.text }); }
    else if (e.key === "Tab" || (cmd && /^[1-5o]$/.test(e.key))) take();
    else { if (!cmd && !e.altKey && document.activeElement !== input && (e.key.length === 1 || e.key === "Backspace")) input.focus(); e.stopImmediatePropagation(); } // typing goes to the field, also after a click elsewhere
  }, true);
  // In Ask no letter runs the search behind it: that costs time with very many texts, and going back to Search runs it once.
  addEventListener("input", (e) => {
    if (!on || e.target !== input) return;
    e.stopImmediatePropagation();
    app.redraw();
    if (!input.value.trim() && now) home();
  }, true);

  /** For the scripted runs (mac/e2e/ask*.json). */
  window.__askTest = {
    on: () => on, set, offer, view: () => view, now: () => now, ask: (text) => { set(true); input.value = text; return ask(text); },
    engine(fn) { fake = fn; draw(); }, state: (s) => window.__ask.state(s), ready, reads: (shape, o) => Object.assign(READS[shape], o), text: () => page.textContent, html: () => page.innerHTML, texts: () => shown.map((d) => d.guid), done: () => !!now?.done, people: (text) => plan(app.index, text, {}).people,
  };
  tell("state");
  const typed = () => input.value.trim();
  return { offer, take: carry, placeholder: () => (on ? "Ask about your texts" : null), unasked: () => on && !!typed() && typed() !== talked[0]?.question };
}
