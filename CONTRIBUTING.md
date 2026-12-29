# Contributing

The most useful thing is a report: did it work with your TV? Use the issue form. It takes a minute.

For code:

1. Open an issue first for anything bigger than a small fix.
2. Run the tests. They never contact a real TV.
3. Try it on a real TV and write the model in the pull request. A passing test is not proof here: an early version passed every test while the real TV refused to open any app.
4. In `SSAPProtocol.swift`, do not change or reorder the signed permission list. The TV checks it against a signature and answers `401 insufficient permissions` if it differs.

Never commit `Config/Local.xcconfig`, a TV's hardware address or a pairing key.

Ideas that would help many people: an Android version, more languages, webOS 22 and later reports.
