# How the search works

The code is [`web/mac/lists.js`](../web/mac/lists.js) (what stands where) and [`web/src/engine.js`](../web/src/engine.js) (what is close). Nothing here needs the internet.

## What stands first

The texts stand in four groups, one after the other:

1. **Your very words, side by side and in the order you typed them.** For one word: that word. The newest on top.
2. **Your very words, close together,** with at most five others between them. The newest on top.
3. **Your words as the beginning of a word:** "easy" finds "easygoing". The newest on top.
4. **Everything else, the best fit first:** your words far apart, another spelling ("tonite" for tonight), another form ("went" for "go"), and what means the same.

The heading "Similar" stands after the first group that has a text. So what you see first is the closest that there is.

- Capitals, accents and signs make no difference: "im" finds "I'm", and "wifi" finds "wi-fi". But a sign that you type counts: "$40" finds "$40" first. Words in quotes stand there exactly so.
- Only the letters that you typed are bright. The rest of the text stands back.
- A word is a word first, also when it means a time. "today" finds every text that says it. Beside it a small button offers the texts that are from today.
- A name says who. "maya dinner" is what others say about a dinner with Maya, and what she says about one.
- An address, a link, a number or a code finds only texts with those very letters and digits, also at the beginning of a longer one, or nothing. iFind may correct a typo in a word, but never a digit. When a word is in no text, a line says so.

## What means the same

The meaning comes from a model that runs on your Mac. It turns each text into 768 numbers, once, and your search too. Texts that mean nearly the same have nearly the same numbers: "phone charger" finds "ugh 2% and mine is at home". A text also gets a little from its neighbors, because an answer often stands right after its question.

## Photos, files, links and places

macOS reads the words in a photo, a PDF or the preview of a link, and says what a photo shows ("dog", "receipt"). iFind keeps those words, so that it reads each one only once. They stand in the same four groups as the texts.

What is only in iCloud is not on your Mac, so iFind knows who sent it and when, and not what is in it.

## The model

It is [all-mpnet-base-v2](https://huggingface.co/sentence-transformers/all-mpnet-base-v2), trained further for short texts. A ready-made model knows that "charger" and "cable" belong together. It does not know that "2% and mine is at home" is about one. So it learned from 9,818 made-up texts with 28,908 searches ([`pairs.txt`](../mac/model/pairs.txt), written by AI models): each search has to pick its text among many others.

[`train.py`](../mac/model/train.py) trains it, and [`convert.py`](../mac/model/convert.py) makes it small enough for the app (81 MB).

## What holds it

The checks run in the real app, on made-up chats, before each change goes in:

- Every text comes in, also from a database with gaps, deleted texts, and old texts that iCloud brought last.
- The rules above, one check for each.
- Every text that Messages finds for the same letters, iFind finds too. This check runs only in my own repository.

## What we looked at first

| App | What we liked |
| --- | --- |
| [Slack](https://slack.com/help/articles/202528808) | `from:` and `has:`, and suggestions while you type |
| [Telegram](https://telegram.org/blog/filters-anonymous-admins-comments) | A name or a date in the field is offered as a filter |
| [WhatsApp](https://faq.whatsapp.com/1131773267485499) | Photos, links and documents before you type a word |
| [Messages](https://support.apple.com/guide/messages/icht6d66aae3/mac) | The look. Nobody has to learn it |
| [Spotlight](https://support.apple.com/guide/mac-help/search-with-spotlight-mchlp1008/mac) | A key opens it from everywhere |
