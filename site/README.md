# Olist Warehouse Explorer

A playable guide to this project for people who have never written a line of SQL. It starts with an angry customer and
the nine real files, teaches enough SQL to read the project, then walks through every step with a half-minute film, small games, pictures
you can poke at and three quick questions. It ends with a practice interview that asks something new every time.
Every number comes from the real warehouse.

**Live: [raunakpatil.com/warehouse](https://raunakpatil.com/warehouse)**

13 stations, 13 films, 26 games, 33 picture questions, 70 kinds of interview question.

| Station | Games and simulations | What it teaches |
|---|---|---|
| 1 · The problem | **Look inside the nine files**; which file knows?; find the late parcels by eye | What the data looks like, and why nobody can read it all |
| 2 · Learn SQL | Seven missions with query tiles; now you be the database; twelve moves for the interview | SELECT, WHERE, GROUP BY, ORDER BY, JOIN, CTEs, window functions |
| 3 · Load | **Toss nine crates** onto the database; try to beat `COPY` by hand; pull the plug | Bulk loading, transactions, raw-as-text |
| 4 · Check | Be the inspector; rush hour at the gate, you against the automatic checks | Data-quality checks, NULL, unusual vs wrong |
| 5 · Clean | Scrub real city names; find the twins; drag the bad GPS point | Text cleaning, zip-code fallback, median vs average |
| 6 · Model | Sort facts from dimensions; **mix your own question**; spot money that isn't there | Star schema, grain, the fan-out trap |
| 7 · Ask | **Draw your guess** of the reviews curve; make a delivery promise you can keep | The late-delivery finding, RFM, cohorts |
| 8 · Speed up | Search 24 boxes, then follow three signs; too high, too low | Pages, indexes, and what they cost |
| 9 · Rebuild | Build nine tables in an order that works; follow the damage when one breaks | dbt, `ref()`, the DAG, tests |
| 10 · Run nightly | Survive the night shift; new or known?; replay 789 real nights | Watermarks, upserts, idempotence, SCD Type 2 |
| 11 · Lock up | Hand out exactly the right keys; try to break in | Least privilege, row-level security |
| 12 · The answer | Close the case, then write the SQL without help | Turning a result into advice |
| 13 · The interview | Ten questions from three interviewers: pick, find the bug, write the query | Everything above, tested. Each question links to the lesson that taught it |

Every station opens the same way: a film with captions (or read its words instead), three pictures (what comes in, what happens, what comes out), the new words with an
everyday comparison for each, and a bar that jumps to any game in the room.

One real order (`4190ab61…`, 20 days late, 1 star) travels through every station.

## Design

Every order is a ticket: paper, ink, torn edges and a stamp. Indigo means "press this". Lime is our order, where you
are, or a right answer. Orange, mint, lilac and pink always mean raw, staging, warehouse and analytics. Monospace text
is something that literally exists in the database. On top of each game stands a small 3D scene with a host: right
answers build it (a query, a full rack, a graph, a sunrise), wrong ones shake it. Sounds are off until you turn them on.

It works with a thumb, a mouse and mostly with a keyboard, down to 360 px wide, and stands still for people who ask
their device for less motion.

## The films

The films are code too: three.js scenes on a timeline, rendered to video with HyperFrames and ffmpeg. The narrator is
Kokoro, a free voice that runs offline. The sources are in [`films/`](../films).

## Run it

```powershell
# 1. Export fresh data from your warehouse (needs the database running)
.\.venv\Scripts\python site\build_data.py
.\.venv\Scripts\python site\build_games.py
# 2. Serve the folder (ES modules don't load from file://)
python -m http.server 8765 --directory site
# 3. Open http://localhost:8765
```

No build step and no outside requests: the libraries and fonts are copied into the folder, with their licences
(three.js 0.188, cannon-es 0.20, sql.js and Tone.js 15 are MIT; the fonts are OFL). It's a static folder, so it can be published as it is.

## Files

```
index.html            the shell: tracking line, one station on screen at a time
css/site.css          the design system
js/main.js            the router: builds a station when you arrive, frees its 3D canvas when you're far away
js/content.js         station texts and the 33 picture questions
js/flow.js            the three small pictures at the top of each station
js/stations/*.js      one module per station: its first game and its explainers
js/games/*.js         the second game of each station, the file explorer and the question mixer
js/scenes/*.js        the 3D scenes, and the little people in them (folk.js)
js/interview/*.js     the interview: lessons and the question machine
js/lib/               game frame and its live scene (cast.js), film player, sounds, motion, SQL engine, glossary, progress
film/                 13 films: video, poster and captions
data/site.json        tables, checks, analyses, lineage, logs (build_data.py)
data/geo.json         19,010 zip medians and a sample of raw GPS points (build_data.py)
data/play.json        the guide order and the game material (build_games.py)
data/sample.json      five related orders as they appear in all nine files (build_games.py)
data/lab.json         1,500 real orders for the in-browser database (build_games.py)
```
