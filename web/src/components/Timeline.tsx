import { useEffect, useLayoutEffect, useRef, useState } from "react";
import {
  clamp,
  clock,
  type Flag,
  type Model,
  models,
  type Note,
  pitchName,
  type Span,
  windowAt,
} from "@/lib/music";

type Props = {
  audio?: AudioBuffer;
  notes: Record<Model, Note[]>;
  pair: Map<Note, Note>;
  flags: Flag[];
  mode: Model | "overlay" | "differences";
  view: Span;
  selection: Span | null;
  position: number;
  duration: number;
  onView: (view: Span) => void;
  onSelect: (span: Span | null) => void;
  onSeek: (t: number) => void;
  onFlag: (t: number, p: number) => void;
  fullPitch: boolean;
  both: boolean;
};
const gutter = 50,
  header = 120;
const span = (v: Span) => v.end - v.start;
const visible = (n: Span, v: Span) => n.end >= v.start && n.start <= v.end;
const sharp = (p: number) => [1, 3, 6, 8, 10].includes(p % 12);
function render(
  canvas: HTMLCanvasElement,
  width: number,
  height: number,
  props: Pick<Props, "audio" | "notes" | "pair" | "flags" | "mode" | "view" | "fullPitch" | "both">,
) {
  const { audio, notes, pair, flags, mode, view, fullPitch, both } = props;
  const scale = window.devicePixelRatio;
  canvas.width = width * scale;
  canvas.height = height * scale;
  const c = canvas.getContext("2d");
  if (!c) return;
  const css = getComputedStyle(canvas);
  const token = (s: string) => css.getPropertyValue(`--${s}`).trim();
  const colors = {
    kasper: token("kasper"),
    transkun: token("transkun"),
    match: token("match"),
    flag: token("flag"),
  };
  c.scale(scale, scale);
  const w = width - gutter;
  const x = (t: number) => gutter + ((t - view.start) * w) / span(view);
  const line = (x: number, y: number, x2: number, y2: number, color: string) => {
    c.strokeStyle = color;
    c.beginPath();
    c.moveTo(Math.floor(x) + 0.5, Math.floor(y) + 0.5);
    c.lineTo(Math.floor(x2) + 0.5, Math.floor(y2) + 0.5);
    c.stroke();
  };
  const rect = (x: number, y: number, w: number, h: number, color: string) => {
    c.fillStyle = color;
    c.fillRect(x, y, w, h);
  };
  const label = (s: string, x: number, y: number, color: string) => {
    c.fillStyle = color;
    c.fillText(s, x, y);
  };
  c.font = "10px ui-monospace, Menlo, monospace";
  c.textBaseline = "middle";
  rect(0, 0, width, height, "#11151b");
  rect(0, 0, width, 26, "#1a1f27");
  const pitches = [...notes.kasper, ...notes.transkun, ...flags]
    .filter((n) => visible(n, view))
    .map((n) => n.pitch);
  let lo = 21,
    hi = 108;
  if (!fullPitch) {
    lo = pitches.length ? Math.max(21, Math.min(...pitches) - 3) : 35;
    hi = pitches.length ? Math.min(108, Math.max(...pitches) + 3) : 85;
    if (hi - lo < 32) {
      lo = clamp(Math.round((lo + hi - 32) / 2), 21, 76);
      hi = lo + 32;
    }
  }
  const rh = (height - header) / (hi - lo + 1);
  const y = (p: number) => header + (hi - p) * rh;
  for (let p = hi; p >= lo; p--) {
    const row = y(p);
    rect(0, row, width, rh + 0.2, sharp(p) ? "#13171e" : "#191e26");
    if (p % 12 === 0) line(0, row + rh, width, row + rh, "#343a44");
  }
  const ideal = (span(view) * 85) / w;
  const decade = 10 ** Math.floor(Math.log10(ideal));
  const step = ([1, 2, 5, 10].find((n) => n * decade >= ideal) ?? 10) * decade;
  c.save();
  c.beginPath();
  c.rect(gutter, 0, w, height);
  c.clip();
  for (let j = Math.ceil((view.start * 4) / step); j <= Math.ceil((view.end * 4) / step); j++) {
    const t = (j * step) / 4,
      pos = x(t),
      major = j % 4 === 0;
    line(pos, major ? 16 : 21, pos, 26, "#626977");
    line(pos, 26, pos, height, major ? "#ffffff1a" : "#ffffff09");
    if (major) label(clock(t, step >= 1 ? 0 : step >= 0.1 ? 1 : 2), pos + 5, 13, "#b2b9c5");
  }
  const mid = 73;
  line(gutter, mid, width, mid, "#83b9b44d");
  if (audio) {
    const samples = audio.getChannelData(0);
    const stride = (audio.sampleRate * span(view)) / w;
    const grad = c.createLinearGradient(0, 27, 0, 119);
    grad.addColorStop(0, "#95f7e7");
    grad.addColorStop(0.5, "#4baea4");
    grad.addColorStop(1, "#94f9e8");
    c.fillStyle = grad;
    for (let i = 0; i < w; i++) {
      let min = 0,
        max = 0;
      const a = Math.floor(audio.sampleRate * view.start + i * stride);
      const b = Math.min(samples.length, Math.ceil(a + stride));
      for (let s = a; s < b; s++) {
        const v = samples[s] ?? 0;
        min = Math.min(min, v);
        max = Math.max(max, v);
      }
      c.fillRect(gutter + i, mid - max * 44, 1, Math.max(1, (max - min) * 44));
    }
  }
  for (const model of models) {
    if (mode === "kasper" || mode === "transkun") {
      if (mode !== model) continue;
    }
    for (const n of notes[model]) {
      if (!visible(n, view)) continue;
      const partner = pair.get(n);
      if (partner && mode === "differences") continue;
      const shared = partner && mode === "overlay" && both;
      const color = shared ? colors.match : colors[model];
      const left = x(n.start),
        len = Math.max(1, x(n.end) - left - 1);
      const h = shared ? rh * 0.5 : rh;
      const top = y(n.pitch) + (shared && model === "transkun" ? h : 0);
      c.globalAlpha = 0.71 + (0.29 * n.velocity) / 127;
      rect(left, top + 0.4, len, Math.max(1, h - 0.8), color);
      c.globalAlpha = 1;
      if (!shared && len > 34 && h >= 13)
        label(pitchName(n.pitch), left + 3, top + h / 2, "#10141a");
    }
  }
  for (const f of flags) {
    if (!visible(f, view)) continue;
    c.strokeStyle = colors.flag;
    c.lineWidth = 1.5;
    c.strokeRect(x(f.start), y(f.pitch), Math.max(3, x(f.end) - x(f.start)), rh);
    rect(x(f.start), y(f.pitch) - 4, 5, 5, colors.flag);
  }
  c.restore();
  rect(0, 0, gutter, header, "#1a1f27");
  label("TIME", 12, 13, "#909bad");
  label("WAV", 15, mid, "#86cabf");
  line(0, 26, width, 26, "#343a44");
  line(0, header, width, header, "#39414b");
  rect(0, header, gutter, height - header, "#0c0e13");
  for (let p = hi; p >= lo; p--) {
    const row = y(p);
    if (!sharp(p)) {
      const t = sharp(p + 1) && p !== hi ? rh / 2 : 0;
      const b = sharp(p - 1) && p !== lo ? rh / 2 : 0;
      rect(0, row - t, gutter - 1, rh + t + b - 0.8, p % 12 === 0 ? "#e8f0f7" : "#a8b3c2");
      if (p % 12 === 0 || rh >= 14) label(pitchName(p), 30, row + rh / 2, "#1a2536");
    }
  }
  for (let p = hi; p >= lo; p--) if (sharp(p)) rect(0, y(p) + 0.5, 26, rh - 1, "#1b202a");
  return { hi, rh };
}

export function Timeline(props: Props) {
  const { view, duration, selection, position, onSelect, onView, onSeek, onFlag } = props;
  const canvas = useRef<HTMLCanvasElement>(null);
  const [size, setSize] = useState({ w: 0, h: 0 });
  const [hover, setHover] = useState<{ x: number; y: number; t: number; p: number } | null>(null);
  const drag = useRef<{ start: number; x: number; moving: boolean } | null>(null);
  const layout = useRef<{ hi: number; rh: number } | undefined>(undefined);
  useEffect(() => {
    const el = canvas.current;
    if (!el) return;
    const observer = new ResizeObserver(() => setSize({ w: el.clientWidth, h: el.clientHeight }));
    observer.observe(el);
    return () => observer.disconnect();
  }, []);
  const { audio, notes, mode, pair, flags, fullPitch, both } = props;
  useLayoutEffect(() => {
    if (canvas.current && size.w && size.h)
      layout.current = render(canvas.current, size.w, size.h, {
        audio,
        notes,
        mode,
        pair,
        flags,
        fullPitch,
        view,
        both,
      });
  }, [audio, notes, mode, pair, flags, fullPitch, view, size, both]);
  const x = (t: number) => gutter + ((t - view.start) * (size.w - gutter)) / span(view);
  function point(e: React.MouseEvent) {
    const rect = e.currentTarget.getBoundingClientRect();
    const x = clamp(e.clientX - rect.left, gutter, size.w),
      y = e.clientY - rect.top;
    const t = view.start + ((x - gutter) / (size.w - gutter)) * span(view);
    const p = layout.current
      ? layout.current.hi - Math.floor((y - header) / layout.current.rh)
      : 60;
    return { x, y, t: clamp(t, 0, duration), p };
  }
  return (
    <div className="timeline">
      <canvas
        ref={canvas}
        aria-label="Waveform and piano roll. Drag to select, double click to flag a note."
        onWheel={(e) => {
          const horizontal = Math.abs(e.deltaX) > Math.abs(e.deltaY) || e.shiftKey;
          const t = point(e).t;
          const s = span(view);
          if (horizontal)
            onView(windowAt(view.start + s / 2 + ((e.deltaX || e.deltaY) * s) / 1000, s, duration));
          else {
            const width = clamp(s * Math.exp(e.deltaY * 0.002), 0.25, duration);
            onView(windowAt(t + (0.5 - (t - view.start) / s) * width, width, duration));
          }
        }}
        onPointerDown={(e) => {
          if (e.button !== 0) return;
          const q = point(e);
          if (e.altKey && q.y > header) {
            onFlag(q.t, q.p);
            return;
          }
          const edge =
            selection &&
            (Math.abs(x(selection.start) - q.x) < 6
              ? selection.end
              : Math.abs(x(selection.end) - q.x) < 6
                ? selection.start
                : null);
          drag.current = { start: edge ?? q.t, x: q.x, moving: edge !== null };
          e.currentTarget.setPointerCapture(e.pointerId);
        }}
        onPointerLeave={() => setHover(null)}
        onPointerMove={(e) => {
          const q = point(e);
          setHover(q);
          const d = drag.current;
          if (!d) return;
          if (Math.abs(q.x - d.x) > 3) d.moving = true;
          if (d.moving && Math.abs(q.t - d.start) >= 0.02)
            onSelect({ start: Math.min(d.start, q.t), end: Math.max(d.start, q.t) });
        }}
        onPointerCancel={() => {
          drag.current = null;
        }}
        onPointerUp={(e) => {
          const d = drag.current;
          drag.current = null;
          if (!d) return;
          if (!d.moving) onSeek(point(e).t);
          else if (selection) onSeek(selection.start);
        }}
        onDoubleClick={(e) => {
          const q = point(e);
          if (q.y > header) onFlag(q.t, q.p);
        }}
      />
      {selection && visible(selection, view) && (
        <div
          className="region"
          style={{
            left: Math.max(gutter, x(selection.start)),
            width: Math.min(size.w, x(selection.end)) - Math.max(gutter, x(selection.start)),
          }}
        />
      )}
      {position >= view.start && position <= view.end && (
        <div className="playhead" style={{ left: x(position) }} />
      )}
      {hover && (
        <div
          className="readout"
          style={{
            left: clamp(hover.x + 12, gutter, size.w - 145),
            top: Math.max(0, hover.y - 30),
          }}
        >
          {hover.y > header ? `${pitchName(hover.p)} · ` : ""}
          {clock(hover.t)}
        </div>
      )}
    </div>
  );
}
