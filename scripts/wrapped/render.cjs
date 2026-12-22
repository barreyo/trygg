// Renders <month_dir>/wrapped.html to a silent MP4 by stepping the timeline frame by
// frame in headless Chrome, then encoding with ffmpeg.
//
//   node render.cjs <month_dir> <out.mp4> [fps]
//   ONLY_TIMES=1.2,5,9 node render.cjs <month_dir> <out.mp4>   # PNG stills next to out.mp4
//   ONLY_SCENE_ENDS=1 node render.cjs <month_dir> <out.mp4>    # one still at the end of every scene
const { execFileSync } = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');
const puppeteer = require('puppeteer-core');

const monthDir = path.resolve(process.argv[2] || '.');
const out = path.resolve(process.argv[3] || 'wrapped.mp4');
const fps = Number(process.argv[4] || 30);
const chrome = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';

(async () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'wrapped-'));
  const browser = await puppeteer.launch({ executablePath: chrome, headless: true, args: ['--hide-scrollbars', '--allow-file-access-from-files'] });
  const page = await browser.newPage();
  page.on('pageerror', e => console.error('page error:', e.message));
  await page.setViewport({ width: 1080, height: 1920, deviceScaleFactor: 1 });
  await page.goto('file://' + path.join(monthDir, 'wrapped.html'), { waitUntil: 'networkidle0' });
  await page.evaluate(() => window.fontsReady);
  const total = await page.evaluate(() => window.TOTAL);
  const canvas = await page.$('canvas');

  let stills = process.env.ONLY_TIMES ? process.env.ONLY_TIMES.split(',').map(Number) : null;
  if (process.env.ONLY_SCENE_ENDS) {
    const starts = await page.evaluate(() => window.STARTS);
    stills = starts.map((s, i) => (i + 1 < starts.length ? starts[i + 1] : total) - 0.05);
  }
  if (stills) {
    const ids = await page.evaluate(() => window.SCENE_IDS);
    for (const [i, t] of stills.entries()) {
      await page.evaluate(t => window.renderFrame(t), t);
      const name = process.env.ONLY_SCENE_ENDS ? `still-${String(i).padStart(2, '0')}-${ids[i].replace(':', '')}.png` : `still-${t}.png`;
      await canvas.screenshot({ path: path.join(path.dirname(out), name) });
    }
    await browser.close();
    return;
  }

  const frames = Math.ceil(total * fps);
  for (let f = 0; f < frames; f++) {
    await page.evaluate(t => window.renderFrame(t), f / fps);
    await canvas.screenshot({ path: path.join(tmp, `f${String(f).padStart(5, '0')}.jpg`), type: 'jpeg', quality: 95 });
    if (f % 100 === 0) console.log(`frame ${f}/${frames}`);
  }
  await browser.close();

  execFileSync('ffmpeg', ['-y', '-loglevel', 'error', '-framerate', String(fps), '-i', path.join(tmp, 'f%05d.jpg'),
    '-c:v', 'libx264', '-preset', 'slow', '-crf', '18', '-pix_fmt', 'yuv420p', '-movflags', '+faststart', out], { stdio: 'inherit' });
  fs.rmSync(tmp, { recursive: true, force: true });
  console.log('wrote', out, `(${total.toFixed(1)}s)`);
})();
