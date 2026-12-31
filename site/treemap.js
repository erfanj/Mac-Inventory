// Divides a rectangle among the contents of a folder. This is the app's own method, translated from
// Core/Sources/InventoryCore/Treemap. docs/DESIGN.md explains it.

/** How steep the cushion of a tile is, and the one under a whole folder. */
const tileRidge = 0.52;
const folderRidge = 0.22;
const ridgeFalloff = 0.85;

/** Folders further down aren't drawn, because their contents cover them completely. */
export const visibleFolders = 3;

/**
 * @param root The folder that fills the map.
 * @param scale Pixels per point.
 * @returns Cells with their edges in pixels. Each folder is directly followed by the cells inside it.
 */
export function makeLayout(root, width, height, scale, titleHeight) {
  const cells = [];
  const folderGap = 3 * scale;
  const minimumArea = 12 * scale * scale;

  const raise = ([left, right, top, bottom], by) => [left + by, right - by, top + by, bottom - by];

  /** The slopes of a folder's surface at the edges of a box inside it. */
  function surface(box, outer, slopes) {
    const dx = (slopes[1] - slopes[0]) / (outer.right - outer.left);
    const dy = (slopes[3] - slopes[2]) / (outer.bottom - outer.top);
    return [
      slopes[0] + dx * (box.left - outer.left), slopes[0] + dx * (box.right - outer.left),
      slopes[2] + dy * (box.top - outer.top), slopes[2] + dy * (box.bottom - outer.top),
    ];
  }

  function append(node, role, box, slopes, kind, depth) {
    const key = role === 'rest' ? restOf(node) : node;
    const cell = { node, role, key, ...box, slopes, kind, depth, end: cells.length + 1, inset: 0, radius: 0, title: 0 };
    cells.push(cell);
    return cell;
  }

  function place(node, box, around, depth) {
    const width = box.right - box.left;
    const height = box.bottom - box.top;
    const isOpen = node.children?.length > 0 && Math.min(width, height) >= 2 && width * height >= minimumArea * 2;
    const ridge = !isOpen ? tileRidge : depth === 0 ? 0 : folderRidge * ridgeFalloff ** (depth - 1);
    const slopes = raise(around, ridge);
    const cell = append(node, isOpen ? 'folder' : 'item', box, slopes, node.kind, depth);
    if (!isOpen) return;

    let content = { ...box };
    const gap = depth === 1 ? folderGap : depth === 2 ? Math.floor(folderGap / 2) : 0;
    if (gap > 0 && Math.min(width, height) > 12 * gap) {
      content = { left: box.left + gap, top: box.top + gap, right: box.right - gap, bottom: box.bottom - gap };
      cell.inset = Math.round(gap / 3);
      cell.radius = (gap - cell.inset) * 3;
    }
    if (titleHeight > 0 && depth >= 1 && depth <= 3) {
      const room = [5, 7, 11][depth - 1] * titleHeight * scale;
      if (width >= room && height >= room) {
        cell.title = titleHeight * scale;
        content.top = box.top + cell.title;
      }
    }
    divide(content, node, box, slopes, depth + 1);
    cell.end = cells.length;
  }

  function divide(free, folder, outer, folderSlopes, depth) {
    const items = folder.children;
    let remaining = items.reduce((sum, item) => sum + item.size, 0);
    let position = 0;
    while (position < items.length) {
      const area = (free.right - free.left) * (free.bottom - free.top);
      const largest = items[position].size;
      if (area < 1 || largest <= 0 || remaining <= 0) return;
      const pixelsPerByte = area / remaining;
      if (largest * pixelsPerByte < minimumArea) {
        // Everything left is smaller still, so it becomes one tile.
        const slopes = raise(surface(free, outer, folderSlopes), tileRidge);
        append(folder, 'rest', { ...free }, slopes, items[position].kind, depth);
        return;
      }

      // Fill a row along the shorter side for as long as that makes its tiles more square.
      const isColumn = free.right - free.left >= free.bottom - free.top;
      const side = isColumn ? free.bottom - free.top : free.right - free.left;
      const worstRatio = (row, smallest) => {
        const scaled = (row * row * pixelsPerByte) / (side * side);
        return Math.max(scaled / smallest, largest / scaled);
      };
      let row = largest;
      let next = position + 1;
      let worst = worstRatio(row, largest);
      for (; next < items.length; next++) {
        const candidate = items[next].size;
        const ratio = candidate > 0 ? worstRatio(row + candidate, candidate) : Infinity;
        if (ratio > worst) break;
        worst = ratio;
        row += candidate;
      }

      // Edges are rounded to whole pixels. Neighbours share an edge, so that never leaves holes.
      const thickness = (row * pixelsPerByte) / side;
      const isLast = next === items.length || row >= remaining;
      const box = { ...free };
      if (isColumn) {
        box.right = isLast ? free.right : Math.min(free.right, Math.round(free.left + thickness));
        free.left = box.right;
      } else {
        box.bottom = isLast ? free.bottom : Math.min(free.bottom, Math.round(free.top + thickness));
        free.top = box.bottom;
      }
      if (box.right > box.left && box.bottom > box.top) {
        const origin = isColumn ? box.top : box.left;
        let start = origin;
        let placed = 0;
        for (let index = position; index < next; index++) {
          placed += items[index].size;
          const end = index === next - 1 ? origin + side : Math.round(origin + (side * placed) / row);
          const tile = isColumn ? { ...box, top: start, bottom: end } : { ...box, left: start, right: end };
          start = end;
          if (tile.right > tile.left && tile.bottom > tile.top) {
            place(items[index], tile, surface(tile, outer, folderSlopes), depth);
          }
        }
      }
      remaining -= row;
      position = next;
    }
  }

  place(root, { left: 0, top: 0, right: width, bottom: height }, [0, 0, 0, 0], 0);
  return { root, width, height, cells, positions: new Map(cells.map((cell, position) => [cell.key, position])) };
}

/** Stands for the small files of a folder that share a tile. */
const rests = new WeakMap();
function restOf(folder) {
  if (!rests.has(folder)) rests.set(folder, { folder });
  return rests.get(folder);
}

/** The innermost cell at a point. That's a folder if the point is on its title or in the gap around it. */
export function cellAt(layout, x, y) {
  let found = null;
  let index = 0;
  let end = layout.cells.length;
  while (index < end) {
    const cell = layout.cells[index];
    if (x >= cell.left && x < cell.right && y >= cell.top && y < cell.bottom) {
      found = cell;
      end = cell.end;
      index += 1;
    } else {
      index = cell.end;
    }
  }
  return found;
}

/** A folder and the folders around it, innermost first. */
export function withAncestors(node) {
  const path = [];
  for (; node; node = node.parent) path.push(node);
  return path;
}

/** Where a box ends up when `source` is moved and stretched to cover `target`. */
function mapped(box, source, target) {
  const scaleX = (target.right - target.left) / Math.max(source.right - source.left, 1);
  const scaleY = (target.bottom - target.top) / Math.max(source.bottom - source.top, 1);
  return {
    left: target.left + (box.left - source.left) * scaleX, top: target.top + (box.top - source.top) * scaleY,
    right: target.left + (box.right - source.left) * scaleX, bottom: target.top + (box.bottom - source.top) * scaleY,
  };
}

/**
 * How to get from one layout to another by moving tiles instead of swapping the picture.
 *
 * Tiles without a counterpart move along with the folder around them while they fade in or out. The result has all
 * tiles in the order they have to be drawn. Those from `first` on, as many as the new layout has cells, stay.
 */
export function makeTransition(old, next) {
  const oldBounds = old.cells[0];
  const newBounds = next.cells[0];
  const find = (layout, node) => {
    const position = layout.positions.get(withAncestors(node).find((folder) => layout.positions.has(folder)));
    return position === undefined ? null : layout.cells[position];
  };
  // How the two displayed folders relate decides the direction things move in.
  let start = newBounds;
  let destination = oldBounds;
  const inOld = find(old, next.root);
  const inNew = inOld ? null : find(next, old.root);
  if (inOld) {
    // Zooming in: the new folder grows to fill the view.
    start = inOld;
    destination = mapped(oldBounds, start, newBounds);
  } else if (inNew) {
    // Zooming out: the old folder shrinks to its place in the new one.
    destination = inNew;
    start = mapped(newBounds, destination, oldBounds);
  }

  const isFolder = (cell) => cell.role === 'folder';
  const arriving = [];
  let parents = [];
  next.cells.forEach((cell, index) => {
    while (parents.length && index >= next.cells[parents.at(-1)].end) parents.pop();
    const tile = { cell, before: null, from: start, to: cell, fromSlopes: cell.slopes, toSlopes: cell.slopes, change: 'appears' };
    const match = old.cells[old.positions.get(cell.key)];
    if (match) {
      tile.from = match;
      tile.fromSlopes = match.slopes;
      if (isFolder(match) === isFolder(cell)) {
        tile.change = 'moves';
        tile.before = match;
      }
    } else if (parents.length) {
      const parent = arriving[parents.at(-1)];
      tile.from = mapped(cell, parent.to, parent.from);
    }
    arriving.push(tile);
    if (isFolder(cell)) parents.push(index);
  });

  // What leaves is on top and hides what's about to appear. The exception are folders that things inside may come
  // out of. Those are at the bottom.
  const below = [];
  const above = [];
  const leaving = [];
  parents = [];
  old.cells.forEach((cell, index) => {
    while (parents.length && index >= old.cells[parents.at(-1)].end) parents.pop();
    const tile = { cell, before: null, from: cell, to: destination, fromSlopes: cell.slopes, toSlopes: cell.slopes, change: 'leaves' };
    const match = next.cells[next.positions.get(cell.key)];
    if (match) {
      tile.to = match;
      tile.toSlopes = match.slopes;
      if (isFolder(match) === isFolder(cell)) tile.change = 'moves';
    } else if (parents.length) {
      const parent = leaving[parents.at(-1)];
      tile.to = mapped(cell, parent.from, parent.to);
    }
    leaving.push(tile);
    if (tile.change === 'leaves') {
      const staysInside = parents.some((parent) => leaving[parent].change === 'moves');
      (isFolder(cell) && !staysInside ? below : above).push(tile);
    }
    if (isFolder(cell)) parents.push(index);
  });
  return { tiles: [...below, ...arriving, ...above], first: below.length, count: arriving.length };
}

/** A box on the way from one place (`progress` is 0) to another (`progress` is 1). */
export function between(from, to, progress) {
  const mix = (a, b) => a + (b - a) * progress;
  return {
    left: mix(from.left, to.left), top: mix(from.top, to.top),
    right: mix(from.right, to.right), bottom: mix(from.bottom, to.bottom),
  };
}

/**
 * A layout with every cell where it is at some point of the transition to it. When a transition is interrupted, the
 * next one starts from there, so that nothing jumps.
 */
export function stopped(layout, transition, progress) {
  const cells = transition.tiles.slice(transition.first, transition.first + transition.count).map((tile) => ({
    ...tile.cell,
    ...between(tile.from, tile.to, progress),
    slopes: tile.toSlopes.map((slope, edge) => tile.fromSlopes[edge] + (slope - tile.fromSlopes[edge]) * progress),
  }));
  return { ...layout, cells };
}
