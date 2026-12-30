// Lets the map on the left show what the text on the right is about.

import { eachFile, kinds, makeSample, measure } from './sample.js';
import { TreemapView, formatSize } from './map.js';
import { withAncestors } from './treemap.js';

const sample = makeSample();
const allFiles = [];
eachFile(sample, (file) => allFiles.push(file));
const find = (...names) =>
  names.reduce((folder, name) => folder.children.find((child) => child.name === name), sample);

const element = (tag, properties = {}, ...children) => {
  const result = Object.assign(document.createElement(tag), properties);
  result.append(...children);
  return result;
};
const fileCount = (count) => (count === 1 ? '1 file' : `${count.toLocaleString('en')} files`);

// The map and the path below it

const map = new TreemapView(document.querySelector('#map'), kinds);
const path = document.querySelector('#path');

function showPath(cell) {
  const { folder, selection } = map.state;
  const node = cell?.node ?? selection ?? folder;
  const items = withAncestors(node).reverse().map((step) => {
    // Everything around the displayed folder leads back there.
    const isBehind = withAncestors(folder).includes(step) && step !== folder;
    return element('li', {}, isBehind ? element('button', { type: 'button', textContent: step.name, onclick: () => open(step, null) }) : step.name);
  });
  let size = formatSize(node.size);
  if (cell?.role === 'rest') {
    const shown = map.layout.cells.filter((other) => other.node.parent === node && other.role !== 'rest').map((other) => other.node);
    const small = node.children.filter((child) => child.size > 0 && !shown.includes(child));
    items.push(element('li', {}, `${small.length.toLocaleString('en')} small ones`));
    size = formatSize(small.reduce((sum, child) => sum + child.size, 0));
  } else if (node.children) {
    size += `, ${fileCount(node.count)}`;
  }
  path.replaceChildren(element('ol', {}, ...items), element('span', { textContent: size }));
}

function show(state, duration) {
  map.show(state, duration);
  showPath();
}

const open = (folder, selection) => show({ ...map.state, folder, selection });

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

// Nine colours

let chosenKind = 0;
const kindLabel = element('p', { className: 'choice', ariaLive: 'polite' });
const swatches = kinds.map((kind, index) => {
  const swatch = element('button', { type: 'button', title: kind.name, ariaLabel: kind.name, onclick: () => chooseKind(index) });
  swatch.style.setProperty('--light', `#${kind.light.toString(16).padStart(6, '0')}`);
  swatch.style.setProperty('--dark', `#${kind.dark.toString(16).padStart(6, '0')}`);
  return swatch;
});
document.querySelector('#kinds').append(kindLabel, element('div', { className: 'swatches' }, ...swatches));

const ofChosenKind = (cell) => cell.kind === chosenKind;

function chooseKind(index) {
  chosenKind = index;
  const files = allFiles.filter((file) => file.kind === index && file.size > 0);
  kindLabel.replaceChildren(
    element('span', { textContent: kinds[index].name }),
    element('span', { textContent: `${formatSize(files.reduce((sum, file) => sum + file.size, 0))}, ${fileCount(files.length)}` })
  );
  swatches.forEach((swatch, position) => swatch.setAttribute('aria-pressed', position === index));
  show({ ...map.state, isBright: ofChosenKind }, 200);
}

// Search

const field = element('input', { type: 'search', value: 'final', ariaLabel: 'Part of a name', autocomplete: 'off', spellcheck: false });
const result = element('p', { className: 'choice', ariaLive: 'polite' });
const suggestions = ['final', 'backup', 'installer', 'chat'].map((word) =>
  element('button', { type: 'button', textContent: word, onclick: () => { field.value = word; search(); } }));
document.querySelector('#search').append(field, result, element('p', { className: 'words' }, ...suggestions));
field.addEventListener('input', () => search());

let matches = new Set();
const isMatch = (cell) => withAncestors(cell.node).some((node) => matches.has(node));

function search() {
  const text = field.value.trim().toLowerCase();
  matches = new Set();
  let size = 0;
  (function visit(folder) {
    for (const node of folder.children) {
      if (!node.size) continue;
      if (node.name.toLowerCase().includes(text)) {
        matches.add(node);
        size += node.size;
      } else if (node.children) {
        visit(node);
      }
    }
  })(sample);
  result.textContent = !text ? 'Type something.' : matches.size ? `${matches.size.toLocaleString('en')} found, ${formatSize(size)}` : 'Nothing by that name.';
  show({ ...map.state, isBright: text ? isMatch : null }, 200);
}

// Trash

const trash = [];
const freed = element('p', { className: 'choice', ariaLive: 'polite' });
const largest = allFiles.toSorted((a, b) => b.size - a.size).slice(0, 5).map((file) => {
  const button = element('button', { type: 'button', onclick: () => (trash.includes(file) ? putBack(file) : throwAway(file)) });
  const row = element('li', {}, element('span', { textContent: file.name }), element('span', { textContent: formatSize(file.size) }), button);
  return { file, button, row };
});
document.querySelector('#largest').append(element('ul', { className: 'cart' }, ...largest.map(({ row }) => row)), freed);

function throwAway(file) {
  trash.push(file);
  updateTrash();
}

function putBack(file) {
  trash.splice(trash.indexOf(file), 1);
  updateTrash();
}

function updateTrash() {
  measure(sample, (file) => !trash.includes(file));
  for (const { file, button, row } of largest) {
    const isGone = trash.includes(file);
    row.classList.toggle('gone', isGone);
    button.textContent = isGone ? 'Put back' : 'Trash';
    button.ariaLabel = isGone ? `Put ${file.name} back` : `Move ${file.name} to the Trash`;
  }
  const bytes = trash.reduce((sum, file) => sum + file.bytes, 0);
  freed.textContent = bytes ? `${formatSize(bytes)} of room` : 'Nothing thrown away yet';
  if (map.state) show({ folder: sample, selection: null, isBright: null });
}
updateTrash();

// Scanning

let scan = null;
const isScanning = () => scan !== null;

/** Shows what the app shows while it's reading a disk: a map that fills up. */
function startScan() {
  stopScan();
  const foundAfter = new Map();
  const folders = new Map();
  for (const file of allFiles) {
    // Folders are found in any order, and what's inside of them shortly after.
    if (!folders.has(file.parent)) folders.set(file.parent, Math.random() * 0.8);
    foundAfter.set(file, folders.get(file.parent) + Math.random() * 0.2);
  }
  const duration = 1100;
  const start = performance.now();
  const step = () => {
    const time = (performance.now() - start) / duration;
    if (time >= 1) {
      stopScan();
      return show({ folder: sample }, 300);
    }
    measure(sample, (file) => foundAfter.get(file) <= time && !trash.includes(file));
    map.show({ folder: sample }, 300);
    path.replaceChildren(element('span', { textContent: 'Scanning…' }), element('span', { textContent: `${formatSize(sample.size)}, ${fileCount(sample.count)}` }));
  };
  scan = setInterval(step, 160);
  step();
}

function stopScan() {
  if (!isScanning()) return;
  clearInterval(scan);
  scan = null;
  measure(sample, (file) => !trash.includes(file));
}

document.querySelector('#scan').append(element('button', { type: 'button', textContent: 'Scan again', onclick: startScan }));

// What the map shows next to each part of the text

const films = find('Movies', 'Wedding').children.filter((file) => file.name.startsWith('Film'));
const music = find('Music');
const isFilmOrMusic = (cell) => withAncestors(cell.node).some((node) => node === music || films.includes(node));

const steps = {
  everything: () => show({ folder: sample }),
  size: () => show({ folder: sample, isBright: isFilmOrMusic }),
  colours: () => {
    map.state = { folder: sample, selection: null };
    chooseKind(chosenKind);
  },
  inside: () => show({ folder: find('Projects') }, 700),
  name: () => {
    map.state = { folder: sample, selection: null };
    search();
  },
  returns: () => show({ folder: sample }),
  speed: () => startScan(),
};

let current = null;
function enter(step) {
  if (step === current) return;
  current = step;
  stopScan();
  steps[step]();
}

const observer = new IntersectionObserver(
  (entries) => entries.filter((entry) => entry.isIntersecting).forEach((entry) => enter(entry.target.dataset.step)),
  { rootMargin: '-55% 0px -45% 0px' }
);
map.show({ folder: sample }, 0);
showPath();
for (const step of document.querySelectorAll('[data-step]')) observer.observe(step);
