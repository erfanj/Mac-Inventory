// Temporary. node safari.mjs <light|dark> <folder>
import { execFileSync } from 'node:child_process';

const [look, out] = process.argv.slice(2);
const wait = (milliseconds) => new Promise((done) => setTimeout(done, milliseconds));
async function send(method, path, body) {
  const response = await fetch(`http://localhost:4444${path}`, {
    method, body: body && JSON.stringify(body), headers: { 'content-type': 'application/json' },
  });
  const { value } = await response.json();
  if (value?.error) throw new Error(`${path}: ${value.message}`);
  return value;
}
const { sessionId, capabilities } = await send('POST', '/session', { capabilities: { alwaysMatch: { browserName: 'safari' } } });
const session = `/session/${sessionId}`;
const run = (script, ...args) => send('POST', `${session}/execute/sync`, { script, args });
let number = 0;
const photo = (name) => {
  // Safari's own screenshots stay empty on this kind of Mac, so this is one of the whole window.
  const window = execFileSync('build/window', ['Safari']).toString().split('\n')[0];
  execFileSync('screencapture', ['-x', '-o', '-l', window, `${out}/safari-${look}-${String(number++).padStart(2, '0')}-${name}.png`]);
};
try {
  await send('POST', `${session}/window/rect`, { x: 60, y: 30, width: 1440, height: 950 });
  await send('POST', `${session}/url`, { url: 'http://localhost:8123/' });
  await wait(300); photo('loading');
  await wait(2500); photo('start');
  console.log(capabilities.browserVersion, await run('return [innerWidth, innerHeight, devicePixelRatio, document.documentElement.scrollWidth]'));
  const names = await run('return [...document.querySelectorAll("[data-step]")].map((step) => step.dataset.step)');
  for (const name of names.slice(1)) {
    await run('const s = document.querySelector(`[data-step=${arguments[0]}]`); const b = s.getBoundingClientRect(); scrollBy({ top: b.top + b.height / 2 - innerHeight / 2, behavior: "instant" })', name);
    await wait(name === 'speed' ? 2300 : 1300);
    photo(name);
  }
  for (const selector of ['.window', '.captions', '.item', '.item + .item']) {
    await run('document.querySelector(arguments[0]).scrollIntoView({ behavior: "instant" })', selector);
    await wait(700); photo(`part-${selector.replace(/\W+/g, '')}`);
  }
  await run('scrollTo({ top: 1e6, behavior: "instant" })'); await wait(500); photo('end');
  // How smooth is it?
  await run('scrollTo({ top: 0, behavior: "instant" })'); await wait(1500);
  await run(`window.frames = []; const step = (now) => { frames.push(now); if (frames.length < 400 && now - frames[0] < 1500) requestAnimationFrame(step); };
    requestAnimationFrame(step); [...document.querySelectorAll(".label.title")].find((title) => title.textContent.startsWith("Projects")).click()`);
  await wait(2000);
  console.log(look, 'frames in 1.5 s:', await run('return [frames.length, Math.max(...frames.slice(1).map((t, i) => t - frames[i]))]'));
  photo('opened');
} finally {
  await send('DELETE', session);
}
