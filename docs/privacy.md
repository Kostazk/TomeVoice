# Privacy

*For Anagnost 1.0.0, 26 December 2026.*

Anagnost has no account, no advertising, no analytics and no server. What you save, read, quote and
write stays on your phone. Summaries, tags, voices and the reading of pictures are all made on the
phone. Translations are not: DeepL makes them, when you ask for one.

Something leaves the phone only when a feature needs it. This is all of it.

| When you… | What is sent | To |
|---|---|---|
| save an article from a link | a request for that page and its pictures, as a browser makes | that site |
| save a thread from X | which post you asked for | FxTwitter, a public service that shows posts outside X; and X |
| save a video, or get its words | a request for its page, as a browser makes | YouTube, TED, Vimeo or whichever site it is on |
| play a site's own recording | a request for the sound file | that site, or whoever keeps its recordings |
| open a page in the browser inside the app | what any browser sends. What you sign in to stays signed in, on the phone | that site |
| follow reading lists | a request for the lists at the address you gave, every few hours while you use the app. Not what you add or read | whoever keeps them online |
| connect Instapaper | your access token, which articles have come, what you archive and what you highlight | Instapaper |
| have something translated | that article's words and its title, with the key of your account | DeepL. Its terms say what it keeps, which can differ between a free and a paid plan |
| back up to a server of your own | the backup, with your user name and password | the address you typed, and nobody else |
| sync your places over WebDAV or KOReader | places, quotes, bookmarks and reading time. Never the articles, nor anything on a secret shelf | the address you typed |
| download a voice or a model | a request for the file | GitHub or Hugging Face |
| use the older features for books: catalogues, web novels, cloud voices, the AI companion | what each says when you set it up. Cloud voices and the companion need a key of your own, and nothing goes to them without one | the service you choose |

The app also asks GitHub every few hours whether there is a newer version. That can be turned off in
Settings.

GitHub, Hugging Face and the sites above see your phone's internet address, as every site you visit does.

## What is kept where

- Articles, places, quotes, summaries and translations are in the app's own folder, which other apps
  cannot read on Android 11 and later. On older versions, an app you have let into all your files can.
  Uninstalling Anagnost removes them.
- Passwords, keys and tokens are kept there too, and are in no backup.
- Quotes as files, if you turn them on, are plain files in the folder you pick, for you and any app
  that can read that folder. What is on a secret shelf is never written there.
- Backups are not encrypted. Whoever can read the folder or the server they go to can read what you
  saved.
- A backup is never sent to an address on the internet that is not https. Syncing to one asks you first.

## Problems

A problem report is a file you share yourself, with whom you like. It has the app's errors with titles
and personal details taken out, your phone's model and its Android version.
