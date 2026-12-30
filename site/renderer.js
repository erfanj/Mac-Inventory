// Draws the map with the GPU. The shader is the app's, translated from Metal. See TreemapRenderer.swift.

import { visibleFolders } from './treemap.js';

const vertexShader = `#version 300 es
  layout(location = 0) in vec4 fromBox;     // Left, top, right and bottom edge in pixels.
  layout(location = 1) in vec4 toBox;
  layout(location = 2) in vec4 fromSlopes;  // Slope of the surface at the left, right, top and bottom edge.
  layout(location = 3) in vec4 toSlopes;
  layout(location = 4) in vec4 fromColor;   // Linear red, green and blue, then the corner radius.
  layout(location = 5) in vec4 toColor;
  layout(location = 6) in vec4 look;        // Emphasis before and after, then 1 if it's flat, then the change.
  uniform vec2 size;
  uniform float progress;
  out vec2 slope;
  out vec2 fromCenter;
  flat out vec2 halfSize;
  flat out vec4 color;
  flat out vec3 state;  // Emphasis, opacity, and whether it's flat.

  void main() {
    float t = progress;
    vec4 box = mix(fromBox, toBox, t);
    vec4 slopes = mix(fromSlopes, toSlopes, t);
    vec2 unit = vec2(gl_VertexID & 1, gl_VertexID >> 1);
    gl_Position = vec4(mix(box.xy, box.zw, unit) / size * vec2(2, -2) + vec2(-1, 1), 0, 1);
    slope = vec2(mix(slopes.x, slopes.y, unit.x), mix(slopes.z, slopes.w, unit.y));
    halfSize = (box.zw - box.xy) / 2.0;
    fromCenter = (unit * 2.0 - 1.0) * halfSize;
    color = mix(fromColor, toColor, t);
    // New tiles are there before old ones start to fade, so the background never shines through.
    float opacity = look.w == 1.0 ? smoothstep(0.0, 0.4, t) : look.w == 2.0 ? 1.0 - smoothstep(0.4, 1.0, t) : 1.0;
    state = vec3(mix(look.x, look.y, t), opacity, look.z);
  }`;

const fragmentShader = `#version 300 es
  precision highp float;
  uniform vec4 light;     // Direction, then the brightness of what faces away from it.
  uniform vec4 backdrop;  // Linear colour that dimmed tiles fade to, then the strength of highlights.
  in vec2 slope;
  in vec2 fromCenter;
  flat in vec2 halfSize;
  flat in vec4 color;
  flat in vec3 state;
  out vec4 result;

  void main() {
    vec3 lit = color.rgb;
    float opacity = state.y;
    bool isFlat = state.z == 1.0;
    if (!isFlat) {
      float facing = 0.5 + 0.5 * dot(normalize(vec3(-slope, 1)), light.xyz);
      float level = 0.5 + 0.5 * light.z;
      float brightness = light.w + (1.0 - light.w) * (facing * facing) / (level * level);
      float glow = max(0.0, brightness - 1.0);
      lit = clamp(lit * brightness + glow * glow * backdrop.w, 0.0, 1.0);
    }
    lit = mix(backdrop.rgb, lit, mix(0.14, 1.0, state.x));
    vec3 encoded = mix(1.055 * pow(lit, vec3(1.0 / 2.4)) - 0.055, lit * 12.92, lessThanEqual(lit, vec3(0.0031308)));
    float radius = color.w;
    if (isFlat && radius > 0.0) {
      vec2 corner = abs(fromCenter) - halfSize + radius;
      float outside = length(max(corner, 0.0)) + min(max(corner.x, corner.y), 0.0) - radius;
      opacity *= clamp(0.5 - outside, 0.0, 1.0);
    }
    if (!isFlat) {
      // Noise of less than one step hides the bands that large smooth areas would otherwise show.
      float noise = fract(52.9829189 * fract(dot(floor(gl_FragCoord.xy), vec2(0.06711056, 0.00583715))));
      encoded += (noise - 0.5) / 255.0;
    }
    result = vec4(encoded * opacity, opacity);
  }`;

const light = [-0.42, -0.58, 1].map((value) => value / Math.hypot(-0.42, -0.58, 1));

/** The colour behind everything, then those of folders one, two and three levels down. */
const folderColors = {
  light: [0xf4f4f6, 0xe2e3e9, 0xd3d5dd, 0xc5c8d2],
  dark: [0x1b1b1d, 0x2d2d31, 0x3a3a3f, 0x47474d],
};

/** Colour channels in linear light, in which shades can be calculated. */
export function linear(hex) {
  return [16, 8, 0].map((shift) => {
    const value = ((hex >> shift) & 255) / 255;
    return value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4;
  });
}

const attributes = 7;
const changes = { moves: 0, appears: 1, leaves: 2 };

export class Renderer {
  /** @returns null if there's no WebGL 2, or if nothing appears when it draws, like in Safari on some virtual Macs. */
  static make(canvas, kinds) {
    const gl = canvas.getContext('webgl2', { alpha: false, antialias: false, powerPreference: 'low-power' });
    if (!gl) return null;
    const pixel = new Uint8Array(4);
    gl.clearColor(1, 1, 1, 1);
    gl.clear(gl.COLOR_BUFFER_BIT);
    gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, pixel);
    return pixel[0] === 255 ? new Renderer(canvas, gl, kinds) : null;
  }

  constructor(canvas, gl, kinds) {
    Object.assign(this, { canvas, gl, kinds });
    this.prepare();
  }

  /** Also needed after the browser has taken the GPU away for a while. */
  prepare() {
    const gl = this.gl;
    const program = gl.createProgram();
    for (const [type, source] of [[gl.VERTEX_SHADER, vertexShader], [gl.FRAGMENT_SHADER, fragmentShader]]) {
      const shader = gl.createShader(type);
      gl.shaderSource(shader, source);
      gl.compileShader(shader);
      gl.attachShader(program, shader);
    }
    gl.linkProgram(program);
    if (!gl.getProgramParameter(program, gl.LINK_STATUS) && !gl.isContextLost()) {
      throw new Error(gl.getProgramInfoLog(program));
    }
    gl.useProgram(program);
    this.uniforms = Object.fromEntries(
      ['size', 'progress', 'light', 'backdrop'].map((name) => [name, gl.getUniformLocation(program, name)])
    );
    gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
    for (let index = 0; index < attributes; index++) {
      gl.enableVertexAttribArray(index);
      gl.vertexAttribDivisor(index, 1);
    }
    gl.enable(gl.BLEND);
    gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
  }

  /** Hands over all tiles of a transition. After that, each frame only needs a new value for `progress`. */
  load(transition, isDark) {
    const theme = isDark ? 'dark' : 'light';
    const colors = this.kinds.map((kind) => linear(kind[theme]));
    const folders = folderColors[theme].map(linear);
    const data = new Float32Array(transition.tiles.length * attributes * 4);
    let offset = 0;
    this.staying = { first: 0, count: 0 };

    const isVisible = (cell) => cell && (cell.role !== 'folder' || cell.depth <= visibleFolders);
    const color = (cell) => (cell.role === 'folder' ? [...folders[cell.depth], cell.radius] : [...colors[cell.kind], 0]);
    const box = (edges, inset) =>
      [edges.left + inset, edges.top + inset, edges.right - inset, edges.bottom - inset];

    transition.tiles.forEach((tile, index) => {
      if (index === transition.first) this.staying.first = offset / (attributes * 4);
      // A folder may only be visible on one side, because its depth changes when zooming.
      const cells = [tile.before ?? tile.cell, tile.cell].filter(isVisible);
      if (!cells.length) return;
      const [before, after] = [cells[0], cells.at(-1)];
      data.set(box(tile.from, before.inset), offset);
      data.set(box(tile.to, after.inset), offset + 4);
      data.set(tile.fromSlopes, offset + 8);
      data.set(tile.toSlopes, offset + 12);
      data.set(color(before), offset + 16);
      data.set(color(after), offset + 20);
      const isFlat = after.role === 'folder' ? 1 : 0;
      data.set([before.emphasis ?? 1, after.emphasis ?? 1, isFlat, changes[tile.change]], offset + 24);
      offset += attributes * 4;
      if (index < transition.first + transition.count) {
        this.staying.count = offset / (attributes * 4) - this.staying.first;
      }
    });
    this.count = offset / (attributes * 4);

    const gl = this.gl;
    gl.bufferData(gl.ARRAY_BUFFER, data.subarray(0, offset), gl.STATIC_DRAW);
    gl.uniform4f(this.uniforms.light, ...light, isDark ? 0.08 : 0.12);
    gl.uniform4f(this.uniforms.backdrop, ...folders[0], isDark ? 3.5 : 4.5);
  }

  draw(progress) {
    const gl = this.gl;
    gl.viewport(0, 0, this.canvas.width, this.canvas.height);
    gl.uniform2f(this.uniforms.size, this.canvas.width, this.canvas.height);
    gl.uniform1f(this.uniforms.progress, progress);
    const { first, count } = progress < 1 ? { first: 0, count: this.count } : this.staying;
    for (let index = 0; index < attributes; index++) {
      const stride = attributes * 16;
      gl.vertexAttribPointer(index, 4, gl.FLOAT, false, stride, first * stride + index * 16);
    }
    gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, count);
  }
}
