# Privacy policy

einkreader is a local-first reading app. It has no accounts, no analytics and
no tracking, and nothing you read is stored on a server.

## What stays on your device

Your feeds, articles, downloaded images, reading position, highlights and
settings live in the app's storage on your device. The app keeps no
server-side copy, and removing the app removes this local data. The app can
keep the archive in a folder you choose, such as one synced by another app;
removing einkreader does not necessarily delete those files, so remove them
yourself if you want them gone.

## When the app uses the network

The app only contacts the network to do what you asked it to:

- **RSS / Atom feeds** you add, to fetch their articles (and the linked pages,
  to extract the full text and download images).
- **X (Twitter)**, after you sign in with your own account, to read your
  bookmarks and likes. Sign-in tokens are kept in the platform secure storage
  (Keychain / Keystore) and are sent only to X.
- **Nostr relays** you configure, to read the public notes, bookmarks and
  reactions behind the public key (`npub`) you enter. The app never handles a
  private key.
- **GitHub**, from the app's update check, to ask the Releases API whether a
  newer version exists (and to download it if you accept). It sends no account
  information.

## Sharing

Sharing is always user-initiated. When you choose to share a highlight or note
to X or by email, the app hands that content to the service or app you picked.
Nothing is shared automatically.

## No data collection

There is no account, no analytics, no crash reporting, no advertising ID and no
server-side storage. The app does not sell or share personal data.

## Contact

Questions about this policy? Open an issue at
<https://github.com/kiinami/einkreader/issues>.
