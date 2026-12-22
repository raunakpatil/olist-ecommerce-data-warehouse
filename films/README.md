# The explainer films

Thirteen short films for the [Warehouse Explorer](../site), one per station, made only with code.

| File | What it is |
|---|---|
| `scripts.json` | What the narrator says, line by line, and the floor colour of each film |
| `voice.py` | Speaks every line with [Kokoro](https://github.com/hexgrad/kokoro), a free voice that runs offline, and notes when each word falls |
| `kit.js` | The film set: people, parcels, tables, code cards, camera moves (three.js and GSAP) |
| `scenes/*.js` | What happens in each film, timed to the spoken words |
| `build.mjs` | Writes one page per film, plus the captions |
| `make.mjs` | Renders the pages with [HyperFrames](https://hyperframes.studio) and saves the web versions in `site/film/` |

## Make them again

The built files aren't in Git. You need Node, Python, ffmpeg, the two Kokoro model files, and in `assets/`:
`gsap.min.js` and an `sfx/` folder. The sound effects are the ones that come with HyperFrames, from
[Pixabay](https://pixabay.com/sound-effects/), with their lengths in `sfx/lengths.json`.

```powershell
python films/voice.py <folder with the Kokoro model>
node films/build.mjs
node films/make.mjs
```

Add film names to do only some of them, for example `node films/make.mjs sql load`. One film takes about a minute.
