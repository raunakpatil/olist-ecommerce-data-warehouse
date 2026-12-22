// Renders the films and puts the web versions (720p video, poster, captions) in site/film.
//   node films/build.mjs && node films/make.mjs [film ...]
import { spawnSync } from 'node:child_process'; import fs from 'node:fs'; import path from 'node:path'; import { fileURLToPath } from 'node:url';
const HERE = path.dirname(fileURLToPath(import.meta.url)), OUT = path.join(HERE, 'out'), WEB = path.join(HERE, '..', 'site', 'film'); fs.mkdirSync(WEB, { recursive: true });
const POSTER = { start: 14.4, sql: 20.6, load: 12.4, check: 7, clean: 7, model: 18, ask: 29, speed: 10.6, dbt: 24.4, daily: 4.3, lock: 14.4, answer: 3.35, interview: 3 };
const run = (cmd, args) => { const r = spawnSync(cmd, args, { encoding: 'utf8', shell: cmd === 'npx' }); if (r.status) throw new Error(`${cmd}: ${(r.stderr || r.stdout || '').slice(-900)}`); return (r.stdout || '') + (r.stderr || ''); };
for (const id of process.argv.slice(2).length ? process.argv.slice(2) : Object.keys(POSTER)) {
  const hd = path.join(OUT, `${id}_hd.mp4`), web = path.join(WEB, `${id}.mp4`), t = Date.now();
  run('npx', ['hyperframes', 'render', `"${HERE}"`, '-c', `${id}.html`, '-o', `"${hd}"`, '--quality', 'high', '--quiet', '--skill', 'hyperframes']);
  run('ffmpeg', ['-y', '-v', 'error', '-i', hd, '-vf', 'scale=1280:720:flags=lanczos', '-c:v', 'libx264', '-preset', 'slow', '-crf', '25', '-tune', 'animation', '-g', '60', '-pix_fmt', 'yuv420p', '-af', 'aformat=channel_layouts=mono,loudnorm=I=-16:TP=-2:LRA=11,aresample=48000', '-c:a', 'aac', '-b:a', '96k', '-ac', '1', '-movflags', '+faststart', web]);
  run('ffmpeg', ['-y', '-v', 'error', '-ss', String(POSTER[id]), '-i', hd, '-frames:v', '1', '-vf', 'scale=1280:720:flags=lanczos', '-q:v', '4', path.join(WEB, `${id}.jpg`)]);
  fs.copyFileSync(path.join(OUT, `${id}.vtt`), path.join(WEB, `${id}.vtt`));
  const loud = run('ffmpeg', ['-hide_banner', '-nostats', '-i', web, '-af', 'ebur128=peak=true', '-f', 'null', '-']), pick = (re) => loud.match(re)?.pop();
  console.log(id, `${(fs.statSync(web).size / 1e6).toFixed(2)} MB`, `${loud.match(/Duration: ([\d:.]+)/)[1]}`, 'loud', loud.match(/I:\s+(-[\d.]+)/g).pop(), 'peak', loud.match(/Peak:\s+(-?[\d.]+)/g).pop(), `${Math.round((Date.now() - t) / 1000)}s`);
}
