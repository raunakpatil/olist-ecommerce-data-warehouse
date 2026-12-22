# Olist Warehouse Explorer

A playable guide to this project for people who have never written a line of SQL. It starts with an angry customer and
the nine real files, teaches enough SQL to read the project, then walks through every step with two small games, pictures
you can poke at and three quick questions. Every number comes from the real warehouse.

**Live: [raunakpatil.com/warehouse](https://raunakpatil.com/warehouse)**

12 stations, 24 games, 33 picture questions.

| Station | Games and simulations | What it teaches |
|---|---|---|
| 1 · The problem | **Look inside the nine files**; which file knows?; find the late parcels by eye | What the data looks like, and why nobody can read it all |
| 2 · Learn SQL | Seven missions with query tiles; now you be the database | SELECT, WHERE, GROUP BY, ORDER BY, JOIN |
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

Every station opens the same way: three pictures (what comes in, what happens, what comes out), the new words with an
everyday comparison for each, and a bar that jumps to any game in the room.

One real order (`4190ab61…`, 20 days late, 1 star) travels through every station.

## Design

The page takes the word *warehouse* literally: shipping labels as headers, a tracking line as navigation, floor tape
around the games. Yellow means "you can touch this". Blue, green, violet and orange always mean raw, staging,
warehouse and analytics. Monospace text is something that literally exists in the database.

It works with a thumb, a mouse and mostly with a keyboard, down to 360 px wide.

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
(three.js 0.188, cannon-es 0.20 and sql.js are MIT; the fonts are OFL). It's a static folder, so it can be published as it is.

## Files

```
index.html            the shell: tracking line, one station on screen at a time
css/site.css          the design system
js/main.js            the router: builds a station when you arrive, frees its 3D canvas when you're far away
js/content.js         station texts and the 33 picture questions
js/flow.js            the three small pictures at the top of each station
js/stations/*.js      one module per station: its first game and its explainers
js/games/*.js         the second game of each station, the file explorer and the question mixer
js/scenes/*.js        the 3D scenes
js/lib/               game frame, SVG picture kit, SQL engine, glossary, progress, three.js wrapper
data/site.json        tables, checks, analyses, lineage, logs (build_data.py)
data/geo.json         19,010 zip medians and a sample of raw GPS points (build_data.py)
data/play.json        the guide order and the game material (build_games.py)
data/sample.json      five related orders as they appear in all nine files (build_games.py)
data/lab.json         1,500 real orders for the in-browser database (build_games.py)
```
