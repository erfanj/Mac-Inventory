// Lets the map show what the text next to it is about.

import { eachFile, kinds, makeSample, measure } from './sample.js';
import { TreemapView, formatSize } from './map.js';
import { withAncestors } from './treemap.js';

const sample = makeSample();
const allFiles = [];
eachFile(sample, (file) => allFiles.push(file));
const find = (...names) => names.reduce((folder, name) => folder.children.find((child) => child.name === name), sample);

function element(tag, properties = {}, ...children) {
  const result = Object.assign(document.createElement(tag), properties);
  result.append(...children);
  return result;
}

const button = (textContent, onclick, properties) => element('button', { type: 'button', textContent, onclick, ...properties });
const fileCount = (count) => (count === 1 ? '1 file' : `${count.toLocaleString('en')} files`);
const total = (files) => files.reduce((sum, file) => sum + file.size, 0);

// The map and the path below it

const map = new TreemapView(document.querySelector('#map'), kinds);
const path = document.querySelector('#path');

/** Shows where something is and how large it is. Without a cell, that's the selection or the folder that fills the map. */
function showPath(cell) {
  const { folder, selection } = map.state;
  const node = cell?.node ?? selection ?? folder;
  const enclosing = withAncestors(folder).slice(1);
  const items = withAncestors(node).reverse().map((step) =>
    element('li', {}, enclosing.includes(step)
      ? button(step.name, () => open(step))
      : element('span', { textContent: step.name })));
  let size = formatSize(node.size);
  if (cell?.role === 'rest') {
    const shown = new Set(map.layout.cells.map((other) => other.role !== 'rest' && other.node));
    const small = node.children.filter((child) => child.size > 0 && !shown.has(child));
    items.push(element('li', {}, element('span', { textContent: `${small.length.toLocaleString('en')} small ones` })));
    size = formatSize(total(small));
  } else if (node.children) {
    size += `, ${fileCount(node.count)}`;
  }
  path.replaceChildren(element('ol', {}, ...items), element('span', { textContent: size }));
}

function show(state, duration) {
  map.show(state, duration);
  // Without WebGL, there's only a picture, which always shows everything.
  if (map.renderer) showPath();
}

/** Goes into a folder or back out of it. */
function open(folder, selection = null) {
  // What's picked by its kind or its name stays bright.
  const isBright = current === 'size' ? null : map.state.isBright;
  show({ folder, selection, isBright });
}

map.addEventListener('hover', ({ detail }) => isScanning() || showPath(detail));
map.addEventListener('open', ({ detail: { node } }) => {
  if (isScanning()) return;
  const steps = withAncestors(node);
  const next = steps[steps.indexOf(map.state.folder) - 1];
  if (next?.children) open(next, node === next ? null : node);
  else if (next) open(map.state.folder, node);
});

addEventListener('keydown', (event) => {
  if (event.target.matches('input')) return;
  const { folder } = map.state;
  if (event.key === 'Escape' && folder.parent) open(folder.parent, folder);
  if (event.key === 'z' && (event.metaKey || event.ctrlKey) && trash.length) {
    event.preventDefault();
    putBack(trash.at(-1));
  }
});

// Comes in nine colours

let chosenKind = 0;
const kindLabel = element('p', { className: 'choice', ariaLive: 'polite' });
const swatches = kinds.map((kind, index) => {
  const swatch = button('', () => chooseKind(index), { title: kind.name, ariaLabel: kind.name });
  for (const look of ['light', 'dark']) {
    swatch.style.setProperty(`--${look}`, `#${kind[look].toString(16).padStart(6, '0')}`);
  }
  return swatch;
});
document.querySelector('#kinds').append(kindLabel, element('div', { className: 'swatches' }, ...swatches));

const isChosenKind = (cell) => cell.kind === chosenKind;

function chooseKind(index) {
  chosenKind = index;
  const files = allFiles.filter((file) => file.kind === index && file.size > 0);
  kindLabel.replaceChildren(
    element('span', { textContent: kinds[index].name }),
    element('span', { textContent: `${formatSize(total(files))}, ${fileCount(files.length)}` }),
  );
  swatches.forEach((swatch, position) => { swatch.ariaPressed = position === index; });
  show({ ...map.state, isBright: isChosenKind }, 200);
}

// Ask for it by name

const field = element('input', {
  type: 'search', value: 'final', ariaLabel: 'Part of a name', autocomplete: 'off', spellcheck: false, oninput: search,
});
const result = element('p', { ariaLive: 'polite' });
const words = ['final', 'backup', 'installer', 'chat'].map((word) => button(word, () => {
  field.value = word;
  search();
}));
document.querySelector('#search').append(field, result, element('p', { className: 'words' }, ...words));

let matches = new Set();
const isMatch = (cell) => withAncestors(cell.node).some((node) => matches.has(node));

function search() {
  const text = field.value.trim().toLowerCase();
  matches = new Set();
  (function visit(folder) {
    for (const node of folder.children) {
      if (!node.size) continue;
      if (text && node.name.toLowerCase().includes(text)) matches.add(node);
      else if (node.children) visit(node);
    }
  })(sample);
  if (matches.size) result.textContent = `${matches.size.toLocaleString('en')} found, ${formatSize(total([...matches]))}`;
  else result.textContent = text ? 'Nothing here by that name.' : 'Everything';
  show({ ...map.state, isBright: text ? isMatch : null }, 200);
}

// Easy returns

const trash = [];
const isThere = (file) => !trash.includes(file);
const refund = element('span');
const largest = allFiles.toSorted((a, b) => b.size - a.size).slice(0, 5).map((file) => {
  const action = button('', () => (isThere(file) ? throwAway(file) : putBack(file)));
  const row = element('li', {}, element('span', { textContent: file.name }), element('span', { textContent: formatSize(file.size) }), action);
  return { file, action, row };
});
document.querySelector('#largest').append(
  element('ul', { className: 'cart' }, ...largest.map(({ row }) => row)),
  element('p', { className: 'choice', ariaLive: 'polite' }, element('span', { textContent: 'Refund when you empty the Trash' }), refund),
);
updateTrash();

function throwAway(file) {
  trash.push(file);
  updateTrash();
}

function putBack(file) {
  trash.splice(trash.indexOf(file), 1);
  updateTrash();
}

function updateTrash() {
  for (const { file, action, row } of largest) {
    row.classList.toggle('gone', !isThere(file));
    action.textContent = isThere(file) ? 'Throw away' : 'Put back';
    action.ariaLabel = `${action.textContent} ${file.name}`;
  }
  const bytes = trash.reduce((sum, file) => sum + file.bytes, 0);
  refund.textContent = bytes ? formatSize(bytes) : '0 GB';
  measure(sample, isThere);
  if (map.state) show({ folder: sample });
}

// Fast delivery

/** When a scan finds each file, from 0 to 1. Large ones come first, so that the map gets finer and finer. */
const findTimes = new Map();
for (const file of allFiles) {
  const siblings = file.parent.children;
  findTimes.set(file, 0.9 * (siblings.indexOf(file) / siblings.length) ** 0.7 + 0.1 * Math.random());
}

let scan = null;
const isScanning = () => scan !== null;

/** Plays what the app shows while it's reading a disk, in the app's own rhythm. It takes as long as in the table. */
function startScan() {
  stopScan();
  if (!map.renderer || matchMedia('(prefers-reduced-motion: reduce)').matches) return show({ folder: sample });
  let time = 0;
  const step = () => {
    time += 0.3 / 1.1;
    if (time > 1) {
      stopScan();
      return show({ folder: sample });
    }
    measure(sample, (file) => findTimes.get(file) <= time - 0.2 && isThere(file));
    map.show({ folder: sample }, 300);
    path.replaceChildren(
      element('span', { textContent: 'Scanning…' }),
      element('span', { textContent: `${formatSize(sample.size)}, ${fileCount(sample.count)}` }),
    );
  };
  scan = setInterval(step, 300);
  step();
}

function stopScan() {
  if (!isScanning()) return;
  clearInterval(scan);
  scan = null;
  measure(sample, isThere);
}

if (map.renderer) document.querySelector('#scan').append(button('Scan again', startScan));

// What the map shows next to each part of the text

const films = find('Movies', 'Wedding').children.filter((file) => file.name.startsWith('Film'));
const music = find('Music');
const isFilmOrMusic = (cell) => withAncestors(cell.node).some((node) => node === music || films.includes(node));

const steps = {
  everything: () => show({ folder: sample }),
  size: () => show({ folder: sample, isBright: isFilmOrMusic }),
  colours: () => {
    map.state = { folder: sample };
    chooseKind(chosenKind);
  },
  inside: () => show({ folder: find('Projects') }, 700),
  name: () => {
    map.state = { folder: sample };
    search();
  },
  returns: () => show({ folder: sample }),
  speed: startScan,
};

let current = 'everything';

function enter(step) {
  if (step === current) return;
  current = step;
  stopScan();
  steps[step]();
}

const display = document.querySelector('.display');
let observer;
let line;

/** Finds out which part of the text is the current one: the one in the middle of what can be seen of the text. */
function followText() {
  const covered = display.offsetHeight < innerHeight * 0.9 ? display.offsetHeight / innerHeight : 0;
  const newLine = Math.round(100 * (covered + (1 - covered) / 2));
  if (newLine === line) return;
  line = newLine;
  observer?.disconnect();
  observer = new IntersectionObserver(
    (entries) => entries.filter((entry) => entry.isIntersecting).forEach((entry) => enter(entry.target.dataset.step)),
    { rootMargin: `-${line}% 0px ${line - 100}% 0px` },
  );
  for (const step of document.querySelectorAll('[data-step]')) observer.observe(step);
}

// The newest version of the app

/** Asks GitHub what the buttons lead to. Until there's an answer, the page says what was true when it was last changed. */
async function showNewestVersion() {
  const response = await fetch('https://api.github.com/repos/erfanj/Mac-Inventory/releases/latest');
  if (!response.ok) return;
  const release = await response.json();
  const image = release.assets.find((file) => file.name === 'Mac-Inventory.dmg');
  if (!image) return;
  const newest = { version: release.tag_name.replace('v', ''), size: formatSize(image.size) };
  for (const place of document.querySelectorAll('[data-newest]')) place.textContent = newest[place.dataset.newest];
}

startScan();
followText();
addEventListener('resize', followText);
showNewestVersion().catch(() => {});
