# Security

Please report a problem in private: open the [Security tab](https://github.com/jstncg/ifind/security) and click **Report a vulnerability**. Only I see it. You get an answer within a few days.

These are the worst things that could go wrong. If you find one, I want to know today:

- A text, a name or a number leaves the Mac without a question to Ask, or goes to anybody but the company that you connected.
- Another program gets to your messages, or to your key, through iFind.
- iFind writes to the database of Messages or to your contacts.
- A text or a file that somebody sends you makes iFind run something, open something or go online.
- iFind takes an update that is not from me.

## What you should know before you trust it

- **Full Disk Access is a big permission.** Before macOS 27.3 there is no smaller one for messages. So a copy of iFind that somebody changed does not start, and when they sign it anew, macOS does not take it for iFind and gives it nothing. iFind takes no orders from other programs, loads no code from anywhere, and has no plug-ins (`mac/Seal.swift`).
- **It starts a few helpers, and none of the others gets its permission:** `unzip` for documents, a small program of its own for colors, a second iFind (the same signed program, so macOS lets it do what iFind may; it only prepares the model that knows what a text means, reads no text, and ends), `rm` that clears old copies of that model, a small shell that opens iFind again after it moved itself into Applications or had to start anew, the program that looks for a new version, `launchctl` that takes a waiting version away again, and for Ask the program that sends.
- **It keeps itself up to date.** A small program beside iFind, `Contents/Helpers/updater`, does that with [Sparkle](https://sparkle-project.org). Ten minutes after iFind starts, and then once a day, it asks `https://getifind.app/appcast.xml` whether there is a newer version, and loads that from GitHub. It says only "iFind", the same from every Mac: no version, no macOS, no cookie, and no number that stands for you. Both see your internet address, as every website does. It has no permission of iFind, so it cannot read your texts. It takes only a file that I signed, with my update key, or with my Apple certificate if that key is ever lost. And it never takes an older version. The new version goes in when you quit iFind, while nobody uses the Mac, or when you click **Update to … Now** in its menu. The menu of iFind turns it off (**Update Automatically**), and then it never starts, and a version that it has brought already does not go in either. An iFind that you built yourself never asks. [`mac/e2e/update.sh`](mac/e2e/update.sh) tries most of this, on a Mac with an Apple certificate.
- **iFind opens what people send you, by itself, seconds after it arrives.** Also from numbers you do not know: photos, files, and the preview in a link. It uses the readers of macOS for most of that, so keep macOS up to date. The text of a message, web pages, the words in a PowerPoint or Excel file and the length of a film it reads itself.
- **It opens when you log in,** as soon as it lies in Applications. Its menu turns that off. When you open it from its disk image or from Downloads, it puts itself into Applications, and takes the mark of a download off that copy.
- **It notices ⌥ and ⌘, and mouse clicks, in any app.** In Messages, the two keys start a search. A click can mean that you move the Messages window. macOS tells every app about these. iFind uses only the moment. It also asks macOS how long ago the last key, click or scroll was, so that it does not move anything while you work: when, not which key. It cannot see what you type, and does not ask for the permission to (`mac/BothKeys.swift`, `mac/Docking.swift`).
- **macOS has no small switch for the window of Messages.** iFind uses its permission to control Messages only to move and resize that window. An app with this permission could also send texts as you. iFind has no code for that.
- **iFind uses some functions that Apple does not document:** to stay beside the Messages window (SkyLight and AppKit), to write phone numbers as Messages does (IMFoundation), to read the title of a link (LinkPresentation), to start a program without its own permission (`mac/Seal.swift`), and for the look of the panel (AppKit, WebKit and ContactsUI). They are in `mac/WindowServer.swift`, `mac/Docking.swift`, `mac/People.swift`, `mac/ChatDB.swift`, `mac/Look.swift`, `mac/main.swift`, `mac/Seal.swift` and `mac/avatar-colors.m`. All of them work on this Mac only.

## Ask

A search never sends anything. Ask does, and the [README](README.md#what-leaves-your-mac) says what. This is how it is kept small:

- **iFind itself has no network code.** For Ask, only `Contents/Helpers/sender` has (`mac/sender.swift`). iFind starts it for one errand, a question, the list of models, a sign-in or a sign-out, in a sandbox of macOS: it may call port 443 and nothing else, read none of your files, write nothing and start nothing. It knows one fixed address for each company, a second one of OpenAI for the sign-in, and follows no redirect. While you sign in with ChatGPT, it also hears your browser on this Mac.
- **Your key, or your sign-in, lies in the keychain of your Mac,** sealed once more by iFind. The page never sees it, only its last four characters. It goes to its own company and to nobody else. **Remove**, or **Sign Out**, takes it away at once.
- **What strangers wrote to you reaches a model there.** So the model has no tools. Besides an answer, its reply can only ask iFind for more of your texts, twice at most. iFind checks each reply before it shows anything. A bubble is always a real text from your Mac, and links, phone numbers and code in the words of the model are taken out. A text with a trick in it can still make an answer wrong. It cannot make iFind do something.
- iFind asks OpenAI and Google not to store the question, and OpenRouter to use only companies that do not collect it. A company can still keep it for a time, to look for abuse: up to 30 days at [OpenAI](https://developers.openai.com/api/docs/guides/your-data) and [xAI](https://docs.x.ai/developers/faq/security), 55 days at [Google](https://ai.google.dev/gemini-api/docs/abuse-monitoring). For the others, see their terms.

## What iFind keeps, only on this Mac

| What | Why |
| --- | --- |
| The words inside your photos, links and files, and what a photo shows ("receipt", "dog") | So that it reads each one only once |
| For each text, 768 numbers that stand for its meaning | The texts are not in there, but whoever has the numbers can test what your texts are about |
| The number that Messages gave a text, photo, file or link, and a time: for what is missing now, and for each text that somebody edited or unsent | So that old numbers go, and nothing goes too early. It goes when the numbers of the text go, or with the look after that. No word of the text is in there |
| Your last searches and questions, the people you write with most, and whose texts you opened lately | For the page before you type |
| The company that you connected, the last four characters of its key, its models, the number that opens the sealed key, and a random number by which OpenAI knows this Mac | For Ask |
| A copy of a photo, film, recording or PDF that you open from iFind | Preview may not read the folder of Messages. The copies go when iFind ends. One that you changed stays |

All of it lies in `~/Library/Group Containers`, in the folder that ends with `co.ryulabs.ifind`. macOS keeps other apps out of it, unless you allow one, or it has Full Disk Access itself. Time Machine leaves this folder out. Another backup program may copy it.

**What you delete or unsend in Messages goes from here too:** the numbers of a text, and the words inside a photo, a file or a link. iFind looks when it starts, and then once a day. What is missing in two looks, a day apart, goes. One look is not enough, because iCloud can take days to bring all texts to a new Mac. iFind is slower when more than a twentieth of all is missing, or something comes back. Then nothing goes until it has looked on ten days, with no break of two weeks. And for 30 days, only what has been missing for 30 days goes. A text that is edited or unsent loses its old numbers at once.

iFind puts nothing of your texts anywhere else, also not into settings, caches or the log of your Mac. [`mac/e2e/keeps.sh`](mac/e2e/keeps.sh) checks that. There are two exceptions:

- A photo or file that you copy or drag out of iFind also lies in the temporary folder, where other apps can read it. macOS clears that after about three days.
- Quick Look, a part of macOS, draws the first page of your documents for iFind, as it does for Finder. It may keep that small picture in a cache of its own.

**To remove iFind:**

1. In Ask, click **Remove** or **Sign Out**. In the menu of iFind, turn off **Open at Login**, and quit it.
2. Take its permission away in Terminal: `tccutil reset All co.ryulabs.ifind`. macOS keeps it for an app that is gone. From macOS 27.3 on, it does not take back a folder that you picked in the window of iFind (see below).
3. Do the rest in Finder, because macOS does not let Terminal delete the folder with your data. `~/Library` is hidden there: click **Go**, then **Go to Folder**. Delete the app, that folder in `~/Library/Group Containers`, and the empty one with the same name in `~/Library/Application Scripts`.
4. Delete what has `co.ryulabs.ifind` in its name in `Preferences`, `Caches`, `HTTPStorages` and `WebKit`, all in `~/Library`. If you built it yourself, look in `Application Support` too.
5. Empty the Trash. Until then, all of it is still on your Mac.

Two things stay, both in macOS:

- The name iFind, switched off, in the list of what opens at login.
- From macOS 27.3 on, your yes to the Messages folder, and to the one with its photos and files, when you picked them in the window of iFind. I found nothing that takes it back: not the command of step 2, not a restart, and not **Files & Folders** in System Settings. iFind does not stand there, and when you add it and turn it off, it still reads. An app that is gone reads nothing. But an iFind that comes back to this Mac can read your texts at once, without asking. If you never picked a folder there and only added iFind by hand in **Files & Folders**, step 2 takes it back.

## What is not closed

I know of these, and I have no good answer to them yet:

- **Files from strangers are read in the program that may read your texts.** A broken photo or PDF that takes over iFind could read all of them. A separate program without the permission would be safer. Only the helpers above work that way today.
- **An old version of iFind has the same permission as the new one.** macOS knows an app by its signature, not by its age. If a hole is found in a version that I signed, a program on your Mac could bring that old version along and use it. The new version cannot stop that. From macOS 27.3 on, this stays so after you remove iFind, because macOS keeps the folders that you picked.
- **Whoever can use my signing key can make a program that macOS takes for iFind.** The key lies on one Mac, not on GitHub. With my website or my GitHub account as well, somebody could send you that program as an update. The same is true for your own certificate, when you build iFind with it: a program on your Mac that may use it can sign itself as iFind.
- **Rules guess which texts hold a secret.** Ask keeps a text back when it seems to have a code, a password, a card number or a key in it. A secret in unusual words, or a code in the name of a contact, can slip through.
