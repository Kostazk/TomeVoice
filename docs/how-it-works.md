# How Anagnost works

What each part of the app is for, what was tried, what it stands on, and where it stops. The
[changelog](../CHANGELOG.md) says when each came. How the reader, the voices and the book formats work
is in TomeVoice's own design documents ([index](README.md)), which this does not repeat.

Three rules run through all of it:

- **On the phone.** No server, no account, and no key needed for anything to do with articles.
- **By shape, not by site.** A rule that names a website breaks when that website changes. So things are
  told by what they are: a list of rising times with words beside them is a transcript, whoever made it.
- **Lean on what others keep up.** Where an established project does a thing well, it does it here too,
  or is asked for a second opinion.

## Finding the article on a page

A page has menus, sign-up boxes, other stories and comments around the thing you came for, and no two
sites build it alike.

Every page is read three times: by the app's own reader
([`article.dart`](../app/lib/article.dart)), by Firefox's
[Readability](https://github.com/mozilla/readability), and by
[Defuddle](https://github.com/kepano/defuddle), which Obsidian's web clipper uses. The reading that the
others bear out is kept. When one of them stops in the middle, or takes the comments along, the other
two outvote it.

It was tried on 1,050 pages whose text is known, and what went wrong there was put right in general, not
for the page.

*Where it stops:* a page that only shows its text to people who are signed in shows the app nothing
either. The browser inside the app is for that: you sign in there, as you would anywhere, and it stays
signed in. The app does not go round paywalls or "are you a robot" checks.

### A plain look for what is set apart

Some sites put much of their meaning in boxes, tables and columns, and read badly with all of it
stripped away. Keeping their styling would make every article look like its website. So the app asks
only *what a thing is* and draws it in its own hand ([`set_apart.dart`](../app/lib/set_apart.dart)): a
box is a thin frame with a small name, a quotation has a line beside it, a list has its points, a small
table has rows and columns. Colours, sizes and fonts of the site never come along.

## Pasting a page

Select all, copy and paste brings the menus along, and often no address.
[`formed_text.dart`](../app/lib/formed_text.dart) looks for the run of paragraphs that is an article,
takes the headline over it for a title, turns lines that stand alone in bold into headings, and leaves
the rest out. "Keep everything" puts it back. If the copy brought an address, the page is read from there
as well.

A transcript is known by its times, and laid out as speech in paragraphs, without them.

## Threads from X

X shows a thread only to people who are signed in. The app asks
[FxTwitter](https://github.com/FxEmbed/FxEmbed), an open-source service many people use to share posts,
for the post you shared and the rest of its author's thread
([`x_thread.dart`](../app/lib/x_thread.dart)). Quoted posts come along and are marked as quoted, so that a
summary does not take them for the author's own words.

Many threads are photographs of pages. Those are read on the phone
([Tesseract](https://github.com/tesseract-ocr/tesseract)), and the words are put under the picture. A page
in Greek is read a second time for names in Latin letters.

*Where it stops:* if FxTwitter is down or closes, only the words of the one post can be had, from X itself.

## Videos

YouTube allows no other app to take a video's sound, and changes often enough that a project taking it by
force needs mending every month. So the app does not. It opens YouTube's own page inside the app, where
the transcript is a button away, and takes the words that page shows
([`transcript.dart`](../app/lib/transcript.dart), [`video.dart`](../app/lib/video.dart)):

- The transcript is found **by its shape**, not by the names YouTube gives its parts.
- If the button cannot be found, you tap it yourself, and the words are taken when they show.
- On other sites, a transcript written out on the page, or the captions the player carries, will do.

Captions that a machine wrote have no full stops, which leaves a voice without breath. A small model in
the app (from [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx)) puts them in, in English, and changes no
word. The time of every word is kept, for "Watch from here".

## The site's own recording

Many magazines have their articles read out, by people or by machines, and do not say which second belongs
to which sentence. The app finds out for itself ([`recordings.dart`](../app/lib/recordings.dart)): a small
listener ([Whisper](https://github.com/openai/whisper) tiny, 42 MB) hears the recording on the phone, a
little ahead of you, and what it hears is lined up with the text. It need not hear every word right, only
enough of them in order.

So the recording is lit as it is read, can be tapped, sped up and left at a sentence, like any voice. It
plays before all of it has arrived, and is deleted when the article is finished.

*Where it stops:* a recording that says something else than the text (an interview about it, say) plays,
and the place in it is a guess.

## Tags, summaries and chapters

Two models from Alibaba's [Qwen](https://github.com/QwenLM/Qwen3) family run on the phone with
[llama.cpp](https://github.com/ggml-org/llama.cpp)
([`article_metadata.dart`](../app/lib/article_metadata.dart)):

| Model | Size | What for |
|---|---|---|
| 0.8B | 563 MB | up to three tags for everything saved, in seconds |
| 4B | 2.7 GB | summaries, better titles, names for parts: minutes for a long article |

They were picked by trying several on real articles in English and Greek. A smaller one for summaries
got people and arguments wrong too often to be worth its speed.

A small model makes things up, so its answers are held to the text:

- A name in a title or summary that the article never mentions sends it back. If it is still there the
  second time, that sentence goes.
- Tags are chosen from a list, yours first, and not invented.
- Quoted words are marked as quoted. An article that is mostly quotation is summarised as somebody's
  argument, and says whose.
- A summary you have edited, or a tag you have taken off, is never put back.

A long article with headings has its chapters already. One without gets a name for each part, written in
the same reading as the summary. The names are not read aloud, as the author did not write them.

The work goes on with the screen off, gives way while the voice needs the processor, and picks up at the
part it had reached if the phone stops it.

## Translation

[DeepL](https://developers.deepl.com/docs) puts an article, or the words of a video, into English or Greek,
with a key from the reader's own account ([`deepl.dart`](../app/lib/deepl.dart),
[`article_translations.dart`](../app/lib/article_translations.dart)). Nothing is sent before there is a key
and a translation is asked for; then it is that article's words and its title.

The article is not changed. The translation lies over it, paragraph for paragraph
([`translated_text.dart`](../app/lib/translated_text.dart)), which is why your place, quotes and pictures
stay where they are when you go from one to the other. An article has one translation at a time; asked for in
the other language, the first is put aside and can be had again without DeepL.

It is asked for some 8,000 characters at a time, each lot kept as it comes: one that is stopped, or cut off,
goes on from there and pays for nothing twice. DeepL counts characters by the month, so the app asks what is
left first, and does not begin an article that would run out half way.

*Where it stops:* captions that a machine wrote down come out with gaps, and with mistakes where the captions
had them. The phone's own model did this at first. It was slow, half an hour for a long essay, and is no
longer used for it.

## The library

Articles come in faster than they are read, and shelves you must sort by hand do not last. The library is
laid out by where you are (To read, Started, Finished), and To read by what a thing is
([`library_groups.dart`](../app/lib/library_groups.dart)): short things by length, papers by their site or
by an abstract, references and the way they cite, videos as such. Moving one paper to its group teaches the
app about its site.

What you finish is history. What you want to have by you goes in the **anthology**, by hand, because that
is a judgement.

## Finding your way in a long piece

A quarter of an hour's reading and up has an overview at the edge while you scroll
([`article_overview.dart`](../app/lib/article_overview.dart)), like the one in code editors: each paragraph a
few fine lines, headings and pictures where they lie, what you have read darker. Far scrolling brings out the
headings' names. Both go away by themselves.

## From a computer

There is no app for the computer, and none is needed: [Instapaper](https://www.instapaper.com) has a button
for every browser, and a documented interface that a free account may use
([`instapaper.dart`](../app/lib/instapaper.dart)). What is saved there arrives when you open Anagnost.
Finished articles and quotes can go back the other way.

## Reading lists

A list of things to read is a file someone keeps online: a [JSON Feed](https://www.jsonfeed.org/version/1.1/)
each, and an OPML file that names several ([`reading_list.dart`](../app/lib/reading_list.dart)). Both are plain
formats that other readers take too, so a list is not made for this app alone. What a list can say beyond a
feed is under `_anagnost`, and every bit of it is optional: its sections in their order, and for each piece the
section it is in, where and when it came out, how long it is, whether it must be paid for or can be skipped, and
who speaks for it.

The lists are asked for as the app opens, at most every few hours, and only what has changed is sent
([`reading_lists.dart`](../app/lib/reading_lists.dart)). The last good copy of each is kept, so one that is broken
or out of reach is still there to read from. Nothing on them enters the library by itself. A piece that is added
is read from its own page, as a shared link is, and why it was on the list is kept beside it.

Lists of papers most often give arXiv's page about a paper, which has its abstract only. The whole of it is asked
for instead: the page arXiv makes of nearly every paper, or its PDF when there is none, with three seconds between
one request and the next, as arXiv asks of programs. Those pages are made by [LaTeXML](https://math.nist.gov/~BMiller/LaTeXML/),
which names every part of a paper, so its title, its writers and its short formulas are taken from where it says
they are ([`article.dart`](../app/lib/article.dart)).

*Where it stops:* some sites let only a browser in. Nothing is done to get round that: once a site has said no, its
pieces open in the app's own browser, where you see the page, answer what it asks, and save the article from there.
After a month the site is tried again. Of some others the page has only a summary; when what came is short, the
list says how many words there were.

## Quotes and backups

A quote is only yours if it outlives the app. Each article you quote from can have a plain file in a folder
you choose ([`quote_files.dart`](../app/lib/quote_files.dart)), for whichever notes app you use now or later.

Backups go to a folder, to any WebDAV server, or both. On a server everything goes in a folder of its own,
named under the address before you save it. Nothing outside it is read, changed or removed.

## Greek

Greek is read by voices made for it, with a font whose letters, spaces and punctuation belong together, its own
speed, and capitals without accents as they are written. Its summaries may be in English, which the small model
writes better.
