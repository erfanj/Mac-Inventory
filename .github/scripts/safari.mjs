// Temporary. node safari.mjs <light|dark> <folder>
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import zlib from 'node:zlib';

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

/** @param pixels Rows from the bottom to the top, as WebGL gives them. */
function png(width, height, pixels) {
  const rows = Buffer.alloc((width * 3 + 1) * height);
  for (let y = 0; y < height; y++) {
    let to = y * (width * 3 + 1) + 1, from = (height - 1 - y) * width * 4;
    for (let x = 0; x < width; x++, from += 4) for (let i = 0; i < 3; i++) rows[to++] = pixels[from + i];
  }
  const chunk = (type, data) => {
    const all = Buffer.alloc(12 + data.length);
    all.writeUInt32BE(data.length); all.write(type, 4); data.copy(all, 8);
    all.writeUInt32BE(zlib.crc32(all.subarray(4, 8 + data.length)), 8 + data.length);
    return all;
  };
  const header = Buffer.alloc(13);
  header.writeUInt32BE(width); header.writeUInt32BE(height, 4); header[8] = 8; header[9] = 2;
  return Buffer.concat([Buffer.from('89504e470d0a1a0a', 'hex'), chunk('IHDR', header), chunk('IDAT', zlib.deflateSync(rows, { level: 4 })), chunk('IEND', Buffer.alloc(0))]);
}
let arrived;
const receiver = http.createServer(async (request, response) => {
  const [, name, width, height] = request.url.split('/');
  const parts = []; for await (const part of request) parts.push(part);
  fs.writeFileSync(`${out}/webgl-${look}-${name}.png`, png(+width, +height, Buffer.concat(parts)));
  response.end(); arrived();
}).listen(8125);

const { sessionId, capabilities } = await send('POST', '/session', { capabilities: { alwaysMatch: { browserName: 'safari' } } });
const session = `/session/${sessionId}`;
const run = (script, ...args) => send('POST', `${session}/execute/sync`, { script, args });
const goTo = (address) => send('POST', `${session}/url`, { url: address });
const photo = (name) => {
  // Safari's own screenshots stay empty on this kind of Mac, so this is one of the whole window.
  const window = execFileSync('build/window', ['Safari']).toString().split('\n')[0];
  execFileSync('screencapture', ['-x', '-o', '-l', window, `${out}/safari-${look}-${name}.png`]);
};
const scrollTo = (step) => run('const b = document.querySelector(`[data-step=${arguments[0]}]`).getBoundingClientRect(); scrollBy({ top: b.top + b.height / 2 - innerHeight / 2, behavior: "instant" })', step);
try {
  await send('POST', `${session}/window/rect`, { x: 60, y: 30, width: 1440, height: 950 });
  await goTo('http://localhost:8124/control.html');
  await wait(1000); console.log(capabilities.browserVersion, 'control', JSON.stringify(await run('return window.report')));

  // The page as it is.
  await goTo('http://localhost:8123/'); await wait(2000); photo('start');
  console.log('window', JSON.stringify(await run('return [innerWidth, innerHeight, devicePixelRatio, document.documentElement.clientWidth]')),
    'map', JSON.stringify(await run('return [...document.querySelector("#map").children].map((child) => child.tagName + " " + (child.querySelector("img")?.currentSrc ?? ""))')));
  for (const step of ['colours', 'inside', 'speed']) { await scrollTo(step); await wait(1600); photo(step); }

  // What WebGL draws, straight from Safari, even if it never gets to the screen.
  await goTo('http://localhost:8126/');
  await run(`const draw = WebGL2RenderingContext.prototype.drawArraysInstanced;
    window.errors = [];
    WebGL2RenderingContext.prototype.drawArraysInstanced = function (...all) {
      draw.apply(this, all);
      if (!window.wanted) return;
      const { width, height } = this.canvas;
      window.pixels = new Uint8Array(width * height * 4);
      this.readPixels(0, 0, width, height, this.RGBA, this.UNSIGNED_BYTE, window.pixels);
      window.size = [width, height]; const error = this.getError(); if (error) window.errors.push(error);
    };
    const map = document.querySelector('#map');
    window.points = [map.clientWidth, map.clientHeight];`);
  await wait(2500);
  for (const step of ['everything', 'size', 'colours', 'inside', 'name', 'returns']) {
    if (step !== 'everything') { await scrollTo(step); await wait(1500); }
    // The map draws again when its size changes. First a little smaller, then as before.
    for (const less of [1, 0]) {
      await run('window.wanted = true; document.querySelector("#map").style.setProperty("height", `${window.points[1] - arguments[0]}px`, "important")', less);
      await wait(700);
    }
    await run('window.wanted = false');
    const done = new Promise((resolve) => { arrived = resolve; });
    console.log(look, step, JSON.stringify(await run('fetch(`http://localhost:8125/${arguments[0]}/${window.size.join("/")}`, { method: "POST", mode: "no-cors", body: window.pixels }); return [window.points, window.size, window.errors]', step)));
    await Promise.race([done, wait(8000)]);
  }
} finally {
  await send('DELETE', session);
  receiver.closeAllConnections(); receiver.close();
}
