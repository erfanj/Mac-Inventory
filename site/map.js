// The live map on the page: tiles, labels and markers, and what happens when someone points at them.

import { between, cellAt, makeLayout, makeTransition, stopped, withAncestors } from './treemap.js';
import { Renderer, linear } from './renderer.js';

const titleHeight = 20;
const darkMode = matchMedia('(prefers-color-scheme: dark)');
const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)');

/** The size the way Finder writes it, for example "4.2 GB". */
export function formatSize(bytes) {
  const units = ['bytes', 'KB', 'MB', 'GB', 'TB'];
  let unit = 0;
  for (; bytes >= 999.5 && unit < units.length - 1; unit++) bytes /= 1000;
  const digits = unit < 2 ? 0 : unit === 2 ? 1 : 2;
  return `${Number(bytes.toFixed(digits)).toLocaleString('en')} ${units[unit]}`;
}

export class TreemapView extends EventTarget {
  /**
   * @param element Where the map goes. Has to have a position, so that things can be placed inside of it.
   * @param kinds The kinds of files with their colours.
   */
  constructor(element, kinds) {
    super();
    this.element = element;
    this.kinds = kinds;
    this.state = null;
    this.layout = null;
    this.transition = null;
    this.progress = 1;
    this.labels = new Map();
    this.leavingLabels = [];

    this.canvas = document.createElement('canvas');
    this.canvas.ariaHidden = 'true';
    this.renderer = Renderer.make(this.canvas, kinds);
    if (!this.renderer) {
      // Without WebGL 2, there's only a picture, the same as without JavaScript.
      element.innerHTML = element.querySelector('noscript')?.textContent ?? '';
      return;
    }
    element.append(this.canvas);
    this.overlay = element.appendChild(document.createElement('div'));
    this.overlay.className = 'labels';
    this.hoverMarker = element.appendChild(document.createElement('div'));
    this.hoverMarker.className = 'marker hover';
    this.selectionMarker = element.appendChild(document.createElement('div'));
    this.selectionMarker.className = 'marker selection';

    element.addEventListener('pointermove', (event) => this.pointerMoved(event));
    element.addEventListener('pointerleave', () => this.hover(null));
    element.addEventListener('click', (event) => this.clicked(event));
    this.canvas.addEventListener('webglcontextlost', (event) => event.preventDefault());
    this.canvas.addEventListener('webglcontextrestored', () => {
      this.renderer.prepare();
      this.update(0);
    });
    darkMode.addEventListener('change', () => this.update(0));
    new ResizeObserver(() => this.update(0)).observe(element);
    // A window can move to a screen with a different resolution without changing its size.
    addEventListener('resize', () => this.scale !== devicePixelRatio && this.update(0));
  }

  /**
   * @param state The folder that fills the map, the selected file if there is one, and `isBright`, which tells for a
   *     node whether it stands out. Without that, everything is bright.
   * @param duration Of the animation, in milliseconds.
   */
  show(state, duration = 450) {
    this.state = { selection: null, isBright: null, ...state };
    this.update(duration);
  }

  /** Lays out the current state and moves everything from where it is now to where it belongs. */
  update(duration) {
    const { clientWidth, clientHeight } = this.element;
    if (!this.renderer || !this.state || !clientWidth || !clientHeight) return;
    this.scale = devicePixelRatio;
    const [width, height] = [clientWidth, clientHeight].map((points) => Math.round(points * this.scale));
    const next = makeLayout(this.state.folder, width, height, this.scale, titleHeight);
    if (!next.cells.length) return;
    const { isBright } = this.state;
    if (isBright) for (const cell of next.cells) cell.emphasis = isBright(cell) ? 1 : 0;

    let old = duration > 0 && this.layout ? this.layout : next;
    // Tiles that are still moving continue from where they are.
    if (old !== next && this.progress < 1) old = stopped(old, this.transition, this.progress);
    this.layout = next;
    this.transition = makeTransition(old, next);
    if (this.canvas.width !== width || this.canvas.height !== height) {
      Object.assign(this.canvas, { width, height });
    }
    this.renderer.load(this.transition, darkMode.matches);
    this.hoverMarker.hidden = true;
    this.updateLabels(old);
    this.updateSelection();

    cancelAnimationFrame(this.frame);
    if (duration > 0 && !reducedMotion.matches) {
      let start;
      const step = (now) => {
        start ??= now;
        const time = Math.min((now - start) / duration, 1);
        this.place(time * time * (3 - 2 * time)); // Slow at both ends.
        if (time < 1) this.frame = requestAnimationFrame(step);
      };
      this.place(0);
      this.frame = requestAnimationFrame(step);
    } else {
      this.place(1);
    }
  }

  /** Draws one frame. */
  place(progress) {
    this.progress = progress;
    this.renderer.draw(progress);
    for (const label of [...this.labels.values(), ...this.leavingLabels]) this.placeLabel(label);
    if (this.selected) this.putAround(this.selectionMarker, between(this.selected.from, this.selected.to, progress));
    if (progress === 1) {
      for (const { element } of this.leavingLabels) element.remove();
      this.leavingLabels = [];
    }
  }

  // Labels

  /** Shows titles on large folders and names on large files. They travel with their tile. */
  updateLabels(old) {
    const previous = this.labels;
    for (const { element } of this.leavingLabels) element.remove();
    this.leavingLabels = [];
    this.labels = new Map();
    const { tiles, first, count } = this.transition;
    for (const { cell, from } of tiles.slice(first + 1, first + count)) {
      const [width, height] = [cell.right - cell.left, cell.bottom - cell.top].map((pixels) => pixels / this.scale);
      if (!cell.title && !(cell.role === 'item' && width >= 74 && height >= 38)) continue;
      let label = previous.get(cell.key);
      previous.delete(cell.key);
      if (label && label.isTitle !== cell.title > 0) {
        label.element.remove();
        label = null;
      }
      const change = label ? 'moves' : 'appears';
      label ??= this.makeLabel(cell);
      Object.assign(label, { from, to: cell, change });
      const isLight = this.isLight(cell.kind);
      label.element.className = cell.title
        ? 'label title'
        : `label ${cell.emphasis === 0 ? 'dimmed' : isLight ? 'on-light' : 'on-dark'}`;
      label.size.textContent = formatSize(cell.node.size);
      this.labels.set(cell.key, label);
    }
    // The rest goes, either together with its tile or because the tile has become too small.
    for (const tile of tiles) {
      const label = previous.get(tile.cell.key);
      if (!label) continue;
      previous.delete(tile.cell.key);
      this.leavingLabels.push(Object.assign(label, { from: tile.from, to: tile.to, change: 'leaves' }));
    }
    for (const { element } of previous.values()) element.remove();
    // In the order of the map, so that the Tab key goes from one folder to the next. A moved label loses the focus.
    const focused = document.activeElement;
    this.overlay.append(...[...this.labels.values()].map((label) => label.element));
    if (this.overlay.contains(focused)) focused.focus({ preventScroll: true });
  }

  makeLabel(cell) {
    const isTitle = cell.title > 0;
    const element = document.createElement(isTitle ? 'button' : 'div');
    const name = element.appendChild(document.createElement('span'));
    name.textContent = cell.node.name;
    const size = element.appendChild(document.createElement('span'));
    if (isTitle) {
      element.type = 'button';
      element.addEventListener('click', (event) => {
        event.stopPropagation();
        this.dispatchEvent(new CustomEvent('open', { detail: { node: cell.node } }));
      });
    } else {
      element.ariaHidden = 'true';
    }
    return { element, size, isTitle };
  }

  placeLabel({ element, from, to, change }) {
    const { left, top, right, bottom } = between(from, to, this.progress);
    const [x, y, width, height] = [left, top, right - left, bottom - top].map((pixels) => pixels / this.scale);
    element.style.transform = `translate(${x}px, ${y}px)`;
    element.style.width = `${width}px`;
    element.style.height = element.type === 'button' ? '' : `${height}px`;
    const opacity = change === 'appears' ? this.progress * 2 - 1 : change === 'leaves' ? 1 - this.progress * 2.5 : 1;
    element.style.opacity = Math.max(0, Math.min(1, opacity));
  }

  /** White looks best on strong colours. On light ones, it would be hard to read. */
  isLight(kind) {
    const [red, green, blue] = linear(this.kinds[kind][darkMode.matches ? 'dark' : 'light']);
    return 1.05 / (0.2126 * red + 0.7152 * green + 0.0722 * blue + 0.05) < 2.9;
  }

  // Markers and pointer

  putAround(marker, { left, top, right, bottom }, inset = 0, radius = 0) {
    const [x, y, width, height] =
      [left + inset, top + inset, right - left - 2 * inset, bottom - top - 2 * inset].map((pixels) => pixels / this.scale);
    marker.style.transform = `translate(${x}px, ${y}px)`;
    marker.style.width = `${width}px`;
    marker.style.height = `${height}px`;
    marker.style.borderRadius = `${radius / this.scale}px`;
    marker.hidden = false;
  }

  updateSelection() {
    const { selection, folder } = this.state;
    this.selected = null;
    this.selectionMarker.hidden = true;
    if (!selection || selection === folder) return;
    // If the file is too small to see, the folder around it stands in for it.
    const visible = withAncestors(selection).find((node) => this.layout.positions.has(node));
    const position = this.layout.positions.get(visible);
    if (!position) return;
    const { first, tiles } = this.transition;
    this.selected = { from: tiles[first + position].from, to: this.layout.cells[position] };
  }

  /** The cell under the pointer. */
  cell(event) {
    const bounds = this.element.getBoundingClientRect();
    const [x, y] = [event.clientX - bounds.left, event.clientY - bounds.top].map((points) => points * this.scale);
    return this.layout && cellAt(this.layout, x, y);
  }

  pointerMoved(event) {
    if (event.pointerType === 'mouse' && this.progress === 1) this.hover(this.cell(event));
  }

  hover(cell) {
    if (cell === this.hovered) return;
    this.hovered = cell;
    if (cell?.depth > 0) this.putAround(this.hoverMarker, cell, cell.inset, cell.radius);
    else this.hoverMarker.hidden = true;
    this.dispatchEvent(new CustomEvent('hover', { detail: cell?.depth > 0 ? cell : null }));
  }

  clicked(event) {
    // On the Mac, a double-click opens things. Here, one click is enough, and the second one shouldn't go further.
    if (event.detail > 1) return;
    const cell = this.cell(event);
    if (cell) this.dispatchEvent(new CustomEvent('open', { detail: cell }));
  }
}
