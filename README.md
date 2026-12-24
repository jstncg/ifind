# iFind

**iMessage search, but it actually works.**

<img src="docs/ifind.png" width="860" alt="iFind beside a chat in Messages. A search for dinner lists every text with the word, and the chosen one is lit in the chat.">

A free Mac app that sits beside Messages. Type a word, click a text, and Messages jumps to it. Search never leaves your Mac.

You can also ask a question. Ask is off until you connect an AI company, and then it sends that company the texts it needs.

**[Download for Mac](https://github.com/jstncg/ifind/releases/latest/download/iFind.dmg)** (Apple silicon, macOS 26 or newer), or [build it yourself](#build-it) with one line. More at [getifind.app](https://getifind.app).

## What it finds

<img src="docs/ifind.webp" width="860" alt="A short film: a word is typed, a person is chosen, and a click on a text makes the chat jump to it. Then a search by meaning, and a question that gets its answer, with the texts behind it.">

- **Every text with your words.** The very words come first, the newest on top. Half a word is enough, and a typo is fine.
- **What you meant.** "noise from above" finds "my upstairs people are tap dancing at 3am again".
- **Photos, links, documents and places**, also by the words inside a photo or a PDF. Not those that are only in iCloud.
- **Who and when.** Try `from:maya`, `last week` or `dentist in march`.
- **Answers.** "When does Felix pay me back?" is a question for Ask, the other half of the switch.

The people and chats in the pictures are made up.

## What leaves your Mac

**A search: nothing.** There is no account, no tracking, and no server that gets your texts. Turn off Wi-Fi, and search works the same.

**Ask: your question and the texts it needs.** They go from your Mac straight to the company that you connected, and I see none of it. You sign in with your ChatGPT plan, or give Ask a key of your own (Claude, ChatGPT, Gemini, OpenRouter, Grok, Groq, DeepSeek or Mistral). With each question go:

- the texts that iFind picked for it, up to 5,000 in one request. Often that is hundreds. For an open question the model can ask twice for more, by name, words or days, and iFind sends those too;
- with each text: who wrote it, to whom one of yours went, when, and the name of the group. Of a phone number that is not in your contacts only the last four digits go along, and of a mail address only its front part. The short number of a service, like 262966, goes whole;
- the names of your 60 longest chats, how many texts each has, and its first and last month, but only when iFind finds no name in your question ("who am I neglecting?");
- your last three questions with their answers, when you ask a follow-up.

Below each answer stands how many texts went out. A photo goes along only as the word "photo", a file only as its name, and a link only as the name of its site. A text that seems to have a code, a password or a card number in it stays on your Mac. That is a guess by rules, so it can miss one. What the company does with your question is up to its own terms.

**The look for a new version: nothing about you.** Once a day a small program beside iFind asks getifind.app whether there is a newer iFind, and loads it from GitHub. It says only "iFind", the same from every Mac. Both see your internet address, as every website does. The menu of iFind turns this off: **Update Automatically**. An iFind that you built yourself never asks.

## What it reads

| Where | What for |
| --- | --- |
| `~/Library/Messages` | Your texts, and the photos and files in them. It only reads, and never sends or changes a message |
| `~/Library/Application Support/AddressBook` | The names, numbers, emails and photos of your contacts |
| The settings of Messages | Which chat is open, and how wide the list of chats is |

macOS keeps these locked until you allow it. Up to macOS 27.2 the only key is **Full Disk Access**, which opens more than iFind needs. From macOS 27.3 you allow the Messages folder, then the folder with its photos and files, and Contacts. iFind also asks to control Messages, and uses that only to move and resize its window. Say no, and all the rest still works.

[SECURITY.md](SECURITY.md) has the details: what it keeps, where your key lies, what is not solved yet, and how to remove it.

## Build it

You need Xcode 27. This makes the app in a minute or two, and downloads the model that knows what a text means (81 MB, from this repository) and [Sparkle](https://github.com/sparkle-project/Sparkle), which brings updates:

```sh
git clone https://github.com/jstncg/ifind && bash ifind/mac/build.sh
```

Drag `ifind/mac/build/iFind.app` into Applications and open it. It shows you where to click, so that macOS lets it read your texts. Then press ⌥⌘ in Messages, or ⌥Space in any app, and type. iFind opens when you log in. Its menu at the top of the screen turns that off.

The script signs the app with your own Apple certificate, if you have one. Without one, macOS forgets the permission each time you build again.

## Check it yourself

You do not have to believe me. After the build, in the folder `ifind`:

| Run or read | What it shows |
| --- | --- |
| `bash mac/e2e/no-network.sh mac/build/iFind.app` | iFind has no code that calls the internet. Two small programs beside it do: one for Ask, which knows only the addresses of those companies, and one that looks for a new version |
| `bash mac/e2e/doors.sh` | What another program could try, to read your texts through iFind, and that it fails |
| `bash scripts/check.sh` | All checks that are in this repository, on made-up chats |
| [`mac/sender.swift`](mac/sender.swift) | The program that sends, in one file |
| [`mac/ChatDB.swift`](mac/ChatDB.swift) | The code that reads your texts. It opens the database read-only |
| `bash scripts/same.sh` | The download is this code: it builds the app and compares every file. Without Xcode, compare it with the app that GitHub built, `iFind-built-by-GitHub.zip` in the same release |

The download is signed by my company, Ryu Labs, Inc., and notarized by Apple.

## How it works

- [`mac/ChatDB.swift`](mac/ChatDB.swift) reads the database of Messages, and [`mac/People.swift`](mac/People.swift) the names and photos of your contacts.
- The panel is a small web page inside the app ([`web/`](web)). It keeps your texts in memory, so each letter that you type searches all of them.
- Your very words come first, the newest on top ([`web/mac/lists.js`](web/mac/lists.js)). Below, under "Similar", stands what is close: other forms of a word, typos, and what means the same ([`web/src/engine.js`](web/src/engine.js)).
- For the meaning, a model on your Mac turns each text into 768 numbers, once ([`mac/Meaning.swift`](mac/Meaning.swift)).
- macOS reads the words in your photos, files and link previews, and iFind keeps them for the search ([`mac/Insides.swift`](mac/Insides.swift)).
- A click opens Messages at that very text, and [`mac/Docking.swift`](mac/Docking.swift) keeps the panel beside its window.
- Ask picks the texts that fit your question ([`web/mac/ask-core.js`](web/mac/ask-core.js)). The program that sends them runs in a sandbox and ends after one question.

More about the order of the results and the model: [How the search works](docs/how-search-works.md).

## Help

Something is wrong? [Open an issue](https://github.com/jstncg/ifind/issues), without real names or texts in it. A security problem goes [the private way](SECURITY.md). To change something, see [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[GPL-3.0](LICENSE). You can use iFind, read it, change it and share it. If you share your own version, its code has to be open too. The parts by other people are in [THIRD_PARTY.md](THIRD_PARTY.md).

© 2026 Justin Cheng. iFind is not made by Apple, and iMessage is a trademark of Apple Inc. All other names and signs belong to their owners.
