# Contributing

Thank you for looking into it. A good report helps as much as a change.

**A report:** [open an issue](https://github.com/jstncg/ifind/issues). Everybody can read it, so leave out real names, numbers and texts, also in pictures. A security problem goes [the private way](SECURITY.md).

**A change:**

1. For anything bigger than a fix, open an issue first, so that you do not work for nothing.
2. `bash mac/build.sh` makes the app, `bash scripts/check.sh` runs the checks. They use made-up chats, show no window, and leave your keyboard and your clipboard alone.
3. Use made-up names and texts in tests. Numbers like 416 555 0123 belong to nobody.
4. iFind may never get a way to the internet. `mac/e2e/no-network.sh` fails when it does.
5. A change of what a search shows: `ONLY=whole bash mac/e2e/run.sh` has to stay green, and so do the rules in [How the search works](docs/how-search-works.md).

I write iFind in a private repository, and each version comes here as one commit. So I take your change over by hand, with your name in the message. When you send one, you agree that I may also use it in a version that is not open.
