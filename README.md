<p align="center">
  <img src="app/assets/brand/icon.png" width="128" alt="Anagnost's logo: a capital A with a voice where its crossbar would be">
</p>

<h1 align="center">Anagnost</h1>

<p align="center"><b>Keep the articles you want to read, and have them read aloud.</b><br>
For Android, on the phone itself, with no account.</p>

<p align="center">
  <a href="https://github.com/Kostazk/Anagnost/releases/latest"><b>Download</b></a> ·
  <a href="docs/how-it-works.md">How it works</a> ·
  <a href="docs/privacy.md">Privacy</a> ·
  <a href="CHANGELOG.md">What has changed</a>
</p>

<p align="center">
  <img src="docs/images/to-read.jpg" width="230" alt="To read, in groups by kind: short things, essays and papers">
  &nbsp;
  <img src="docs/images/article.jpg" width="230" alt="An article's page: its title, a summary and its contents">
  &nbsp;
  <img src="docs/images/reader.jpg" width="230" alt="The article in the reader, with a sentence highlighted">
</p>

An *anagnostes* read aloud to others in an ancient Greek or Roman house. Anagnost takes in long
articles, essays, papers, threads and videos, tells you what each is about, and reads it to you
while you walk or cook. What was worth it goes in your anthology.

## Download

**[The latest version](https://github.com/Kostazk/Anagnost/releases/latest)** is an APK for 64-bit
phones with Android 8 or later. Open it on the phone to install it; Android asks once whether your
browser may install apps. After that the app says when there is a newer one.

## What it does

### Takes in what you want to read

- **Links.** Share a page to Anagnost, or come to it with a link copied. The article is found, with
  its headings, pictures, lists, tables and links, and the rest of the page is left behind.
- **Pasted pages.** Select all, copy, paste: it finds the article in that too, and gives it a title.
- **Threads from X**, whole, with their pictures. Words that are only in a picture, such as a
  photographed page, are read out of it and put under it.
- **Videos.** A YouTube video that has captions can be read like an article, in paragraphs, with its
  chapters as headings. Hold a sentence to watch from there.
- **From your computer**, through a free Instapaper account and its browser button.
- **Reading lists** kept online, by you or by others: a weekly digest, a syllabus. You see why each piece
  is on it, and add what you want.
- **Books and documents** as well: EPUB, PDF, Word, Kindle files without DRM, comics and more.

### Reads it to you

- **Natural voices made on the phone**, in Greek as well as English, or the phone's own. The sentence
  being read is lit, and the voice goes on with the screen off.
- **The site's own recording** when it has one (The New Yorker, Aeon, Kathimerini and others), with
  the text still lit in step and every sentence a tap away.
- **Captions, notes, source numbers and emoji** are shown and not read out.
- **Careful and Quick**: two speeds a tap apart, and a speed for each language.

### Tells you what it is

<p align="center">
  <img src="docs/images/greek.jpg" width="230" alt="An article in Greek, with its title and summary in English and an offer to translate it">
  &nbsp;
  <img src="docs/images/video.jpg" width="230" alt="A Spanish video whose words have been translated into English, with a way back to the original">
</p>

- **Tags** for every article, and for long ones a **summary** and a title that says more.
- **Contents**: an article's own headings as chapters, or names for its parts when it has none.
- **Translated into English or Greek** when you ask, by DeepL with a key of your own, and read aloud in it.
  The original stays a tap away.

Tags, summaries and contents are made by models that run on the phone, and nothing is sent anywhere for
them. To be translated, an article is sent to DeepL.

### Is good to read from

<p align="center">
  <img src="docs/images/inner.jpg" width="560" alt="Two pages side by side on the inside screen of a folding phone">
</p>

<p align="center">
  <img src="docs/images/reader-overview.jpg" width="230" alt="The overview at the edge of a long article while it is scrolled">
  &nbsp;
  <img src="docs/images/reader-dark.jpg" width="230" alt="The reader in its dark theme">
</p>

- **One plain look for every site**: boxes, quotations, lists and small tables keep their shape and
  lose the site's colours.
- **An overview** at the edge of a long piece while you scroll, to see where you are in it.
- **Pages or scrolling**, in one column or two. A folding phone's two screens have settings of
  their own.
- **Themes, papers and typefaces**, light and dark.

### Keeps what was worth it

<p align="center">
  <img src="docs/images/finished.jpg" width="230" alt="What has been finished, with a star on what is in the anthology">
</p>

- **To read, Started, Finished**, with short things, essays, papers and videos told apart.
- **An anthology** of what you want to have by you, and your tags as topics.
- **Quotes** and notes, as a file for each article in a folder you choose, for Obsidian, Logseq or
  anything that reads text.
- **Backups** by themselves to a folder, or to your own server over WebDAV.

## What it does not do

- It opens nothing you could not open yourself. For a page that needs your sign-in there is a browser
  inside the app, where you sign in as you would in any other.
- A video's sound stays on YouTube, whose rules let no other app take it.
- The models are small. Summaries are checked for names the article never mentions, but they can still
  miss the point, and a translation of a video's captions has gaps and mistakes.
- The larger model takes 2.7 GB of storage and wants a recent phone. The rest works without it.
- It is made for Android only, in English, and tried on one folding phone. The articles in the pictures
  are made up.

## How it works

[How it works](docs/how-it-works.md) goes through each problem, what was done about it, which projects
it stands on and where its limits are. [Privacy](docs/privacy.md) lists what leaves the phone, when,
and to whom.

There is no Flutter project to open as it is: GitHub Actions puts the Android side together, tests it
and builds the APK (`.github/workflows/build.yml`). [AGENTS.md](AGENTS.md) is the way in for whoever
wants to change something, and [docs/](docs/README.md) has the design.

## Made from TomeVoice

Anagnost began in December 2026 as a copy of **[TomeVoice](https://github.com/Sayandeep1013/TomeVoice)**,
by Sayandeep and its contributors, and stands on it: the voices, the reader, the book formats and much
else are theirs. It has gone its own way, towards articles. If books are what you want read aloud, use
TomeVoice. Please do not report Anagnost's problems there.

Both are free software under the [GPL-3.0](LICENSE).
