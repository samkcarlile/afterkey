import { Button, Spinner } from "@heroui/react";
import { useQuery } from "@tanstack/react-query";
import { useEffect, useMemo, useState } from "react";
import {
  FiChevronLeft,
  FiChevronRight,
  FiDownload,
  FiFlag,
  FiMaximize,
  FiMinus,
  FiMusic,
  FiPause,
  FiPlay,
  FiPlus,
  FiRepeat,
  FiSkipBack,
  FiTrash2,
  FiVolume2,
  FiX,
} from "react-icons/fi";
import { Export, Icon, ModelPanel, type Results } from "@/components/Controls";
import { FlagDialog } from "@/components/FlagDialog";
import { Timeline } from "@/components/Timeline";
import { draftFlag } from "@/lib/flags";
import type { Instrument } from "@/lib/instruments";
import { sourceLabels, sources } from "@/lib/listening";
import {
  api,
  base,
  type Clip,
  clock,
  compare,
  type Detail,
  labels,
  type Model,
  models,
  type Note,
  pitchName,
  type Span,
  type Specs,
  windowAt,
} from "@/lib/music";
import { exportSnapshot } from "@/lib/session";
import { useAnnotations } from "./useAnnotations";
import { usePlayback } from "./usePlayback";
import { useTranscription } from "./useTranscription";

const noNotes: Note[] = [];
const message = (e: unknown) => (e instanceof Error ? e.message : "Unexpected error");
const whole = (duration: number) => ({ start: 0, end: duration });
export function Session({ clip, specs }: { clip: Clip; specs: Specs }) {
  const { duration, id } = clip;
  const url = base(id);

  const detail = useQuery({
    queryKey: ["clip", id],
    queryFn: ({ signal }) => api<Detail>(url, { signal }),
    refetchOnWindowFocus: false,
  });
  const { data } = detail;
  const [error, fail] = useState("");
  const { results, progress, run, repair, missing, onPick } = useTranscription(id, detail, fail);
  const { flag, edit, saving, editable, flags, flagError, start, store } = useAnnotations(
    id,
    detail,
  );
  const a = results.kasper?.id,
    b = results.transkun?.id;
  const kasper = results.kasper?.notes ?? noNotes;
  const transkun = results.transkun?.notes ?? noNotes;
  const notes = useMemo(() => ({ kasper, transkun }), [kasper, transkun]);
  const { count, diff, pair } = useMemo(() => compare(notes.kasper, notes.transkun), [notes]);
  const [mode, display] = useState<Model | "overlay" | "differences">("overlay");
  const [linked] = useState<Span | null>(() => {
    const query = new URLSearchParams(location.search);
    const start = Number(query.get("start"));
    const end = Number(query.get("end"));
    return query.get("clip") === id && start >= 0 && end <= duration && end - start >= 0.02
      ? { start, end }
      : null;
  });
  const initial =
    linked?.start ?? (clip.kind === "synthetic" && duration >= 77 && duration < 79 ? 29 : 0);
  const [view, viewAt] = useState(() =>
    linked
      ? windowAt((linked.start + linked.end) / 2, (linked.end - linked.start) * 1.4, duration)
      : windowAt(initial + 8, 16, duration),
  );
  const [selection, select] = useState<Span | null>(linked);
  const [loop, repeat] = useState(Boolean(linked));
  const [fullPitch, expand] = useState(false);
  const [exporting, setExport] = useState<{ initial: Model; results: Results }>();
  const ready = !!data;
  const {
    source,
    available,
    lastMidi,
    instrument,
    setInstrument,
    rendering,
    alternate,
    listen,
    audio,
    loading,
    playing,
    volume,
    gain,
    position,
    toggle,
    seek,
  } = usePlayback({
    url,
    duration,
    ready,
    results,
    initial,
    loop,
    selection,
    repeat,
    viewAt,
    fail,
  });
  function zoom(factor: number) {
    const center =
      position < view.start || position > view.end ? (view.start + view.end) / 2 : position;
    viewAt(windowAt(center, (view.end - view.start) * factor, duration));
  }
  function jump(dir: number) {
    const next =
      dir > 0
        ? (diff.find((n) => n.start > position + 0.001) ?? diff[0])
        : (diff.findLast((n) => n.start < position - 0.001) ?? diff.at(-1));
    if (next) {
      seek(next.start);
      viewAt(windowAt(next.start, 5, duration));
    }
  }
  function annotate(t: number, p: number) {
    const model =
      source !== "original"
        ? source
        : mode === "transkun" || (!a && models.length > 1)
          ? "transkun"
          : "kasper";
    start(draftFlag(model, notes[model], t, p, duration));
  }
  function clear() {
    select(null);
    repeat(false);
  }
  useEffect(() => {
    function key(e: KeyboardEvent) {
      if (
        (e.target instanceof HTMLElement &&
          e.target.closest("input,textarea,select,[contenteditable=true]")) ||
        document.querySelector('[role="dialog"]') ||
        e.metaKey ||
        e.ctrlKey ||
        e.altKey
      )
        return;
      const index = Number(e.key) - 1;
      const m = sources[index];
      if (m && !loading) {
        e.stopPropagation();
        e.preventDefault();
        listen(m);
        return;
      }
      switch (e.key.toLowerCase()) {
        case "x":
          e.stopPropagation();
          if (!loading && alternate && !e.repeat) listen(alternate);
          break;
        case " ":
          e.stopPropagation();
          toggle();
          break;
        case "arrowleft":
          seek(position - (e.shiftKey ? 5 : 1));
          break;
        case "arrowright":
          seek(position + (e.shiftKey ? 5 : 1));
          break;
        case "l":
          repeat(!loop);
          break;
        case "escape":
          clear();
          break;
        case "0":
          viewAt(whole(duration));
          break;
        case "=":
        case "+":
          zoom(0.5);
          break;
        case "-":
          zoom(2);
          break;
        case "[":
          if (a && b) jump(-1);
          break;
        case "]":
          if (a && b) jump(1);
          break;
        case "f":
          annotate(position, 60);
          break;
        default:
          return;
      }
      e.preventDefault();
    }
    window.addEventListener("keydown", key, true);
    return () => window.removeEventListener("keydown", key, true);
  });
  const both = Boolean(a && b);
  const target = source !== "original" ? source : lastMidi;
  return (
    <>
      <div className="transport row">
        <Icon label="Return to start" press={() => seek(selection?.start ?? 0)}>
          <FiSkipBack />
        </Icon>
        <Button
          isIconOnly
          className="play"
          aria-label={playing ? "Pause" : "Play"}
          isDisabled={loading || !available.length}
          onPress={toggle}
        >
          {loading ? (
            <Spinner size="sm" />
          ) : playing ? (
            <FiPause fill="currentColor" />
          ) : (
            <FiPlay fill="currentColor" />
          )}
        </Button>
        <Icon label="Loop (L)" active={loop} press={() => repeat(!loop)}>
          <FiRepeat />
        </Icon>
        <div className="time">
          {clock(position)} <small>/ {clock(duration, 1)}</small>
        </div>
        <fieldset className="listen row" aria-label="Playback source">
          {sources.map((m, i) => (
            <Button
              key={m}
              aria-pressed={source === m}
              variant="ghost"
              isDisabled={loading || !available.includes(m)}
              className={m}
              onPress={() => listen(m)}
            >
              <kbd>{i + 1}</kbd>
              {sourceLabels[m]}
            </Button>
          ))}
          <span
            title={
              alternate
                ? `Switch to ${sourceLabels[alternate]} (X)`
                : "Run a model to enable MIDI comparison"
            }
          >
            <Button
              variant="ghost"
              className="source-switch"
              aria-label={
                alternate ? `Switch to ${sourceLabels[alternate]}` : "Switch audio and MIDI"
              }
              isDisabled={loading || !alternate}
              onPress={() => alternate && listen(alternate)}
            >
              <kbd>X</kbd>Switch
            </Button>
          </span>
        </fieldset>
        <div className="volume row">
          <FiVolume2 />
          <input
            aria-label="Volume"
            type="range"
            min="0"
            max="1"
            step=".01"
            value={volume}
            onChange={(e) => gain(Number(e.target.value))}
          />
        </div>
        <Button
          variant="secondary"
          isDisabled={!a && !b}
          onPress={() => setExport(exportSnapshot(results, target))}
        >
          <FiDownload />
          Export MIDI
        </Button>
      </div>
      {(error || detail.error) && (
        <div role="alert">
          {error || message(detail.error)}
          <Icon label="Dismiss" press={() => fail("")}>
            <FiX />
          </Icon>
        </div>
      )}
      <div className="workspace">
        <section className="editor">
          <div className="row tools">
            <h2>Piano roll</h2>
            {models.length > 1 && (
              <select
                className="mode"
                aria-label="Piano roll mode"
                value={mode}
                onChange={(e) => display(e.target.value as typeof mode)}
              >
                <option value="overlay">Overlay</option>
                <option disabled={!both} value="differences">
                  Differences
                </option>
                {models.map((m) => (
                  <option key={m} disabled={!results[m]} value={m}>
                    {labels[m]}
                  </option>
                ))}
              </select>
            )}
            <span className="grow" />
            <div className="row sound">
              {rendering ? <Spinner size="sm" aria-label="Rendering MIDI" /> : <FiMusic />}
              <span>MIDI sound</span>
              <select
                aria-label="MIDI instrument"
                value={instrument}
                disabled={loading || rendering || !available.some((key) => key !== "original")}
                onChange={(e) => {
                  setInstrument(e.target.value as Instrument);
                  e.currentTarget.blur();
                }}
              >
                <option value="grand">Grand piano</option>
                <option value="electric">Electric piano</option>
                <option value="pluck">Synth pluck</option>
              </select>
            </div>
            <Button variant="ghost" size="sm" onPress={() => expand(!fullPitch)}>
              {fullPitch ? "88 keys" : "Auto pitch"}
            </Button>
            <Icon label="Zoom out" press={() => zoom(2)}>
              <FiMinus />
            </Icon>
            <span className="mono">{(view.end - view.start).toFixed(1)}s</span>
            <Icon label="Zoom in" press={() => zoom(0.5)}>
              <FiPlus />
            </Icon>
            <Icon label="Fit clip (0)" press={() => viewAt(whole(duration))}>
              <FiMaximize />
            </Icon>
          </div>
          <Timeline
            {...{
              audio,
              notes,
              pair,
              flags,
              mode,
              view,
              selection,
              position,
              duration,
              fullPitch,
              both,
            }}
            onView={viewAt}
            onSelect={select}
            onSeek={seek}
            onFlag={annotate}
          />
          <div className="scroll">
            <input
              aria-label="Pan timeline"
              type="range"
              min="0"
              max={Math.max(0, duration - (view.end - view.start))}
              step="any"
              value={view.start}
              style={
                {
                  "--width": `${((view.end - view.start) / duration) * 100}%`,
                } as React.CSSProperties
              }
              onChange={(e) =>
                viewAt(
                  windowAt(
                    Number(e.target.value) + (view.end - view.start) / 2,
                    view.end - view.start,
                    duration,
                  ),
                )
              }
            />
          </div>
          <div className="row selection">
            {selection ? (
              <>
                <span className="mono">
                  {clock(selection.start)} – {clock(selection.end)}
                </span>
                <span className="tag">{(selection.end - selection.start).toFixed(3)}s</span>
                <Icon label="Zoom to selection" press={() => viewAt(selection)}>
                  <FiMaximize />
                </Icon>
                <Icon label="Clear selection" press={clear}>
                  <FiX />
                </Icon>
              </>
            ) : (
              <span>Drag to select a range</span>
            )}
            <span className="grow" />
            <Button
              variant="ghost"
              size="sm"
              onPress={() => {
                const range = windowAt(position + 2.5, 5, duration);
                select(range);
                seek(range.start);
                repeat(true);
              }}
            >
              <FiRepeat />
              Loop 5s
            </Button>
            <Button
              variant="ghost"
              size="sm"
              isDisabled={!editable}
              onPress={() => annotate(position, 60)}
            >
              <FiFlag />
              Add flag
            </Button>
          </div>
        </section>
        <aside>
          <section>
            <ModelPanel
              specs={specs}
              results={results}
              history={data?.results ?? []}
              onRun={run}
              onRepair={repair}
              missing={missing}
              busy={!!progress || !ready}
              onPick={onPick}
            />
            {progress && (
              <div role="status">
                <Spinner size="sm" />
                {progress}
              </div>
            )}
          </section>
          {models.length > 1 && (
            <section>
              <div className="row justify-between">
                <h2>Agreement</h2>
                <small>±50 ms</small>
              </div>
              {both ? (
                <>
                  <div className="bar">
                    {[count, notes.kasper.length - count, notes.transkun.length - count].map(
                      (n, i) => (
                        <i key={["match", "kasper", "transkun"][i]} style={{ flex: n }} />
                      ),
                    )}
                  </div>
                  <div className="legend">
                    <span>Matched</span>
                    <b>{count}</b>
                    <span>Kasper only</span>
                    <b>{notes.kasper.length - count}</b>
                    <span>Transkun only</span>
                    <b>{notes.transkun.length - count}</b>
                  </div>
                  <div className="row nav">
                    <span>{diff.length} disagreements</span>
                    <span className="grow" />
                    <Icon
                      label="Previous disagreement"
                      press={() => jump(-1)}
                      disabled={!diff.length}
                    >
                      <FiChevronLeft />
                    </Icon>
                    <Icon label="Next disagreement" press={() => jump(1)} disabled={!diff.length}>
                      <FiChevronRight />
                    </Icon>
                  </div>
                </>
              ) : (
                <p className="text-muted">Run both models to compare notes.</p>
              )}
            </section>
          )}
          <section>
            <div className="row">
              <h2>Flags</h2>
              <small>{data?.annotation_revision ? flags.length : "—"}</small>
              <span className="grow" />
              <Icon disabled={!editable} label="New flag" press={() => annotate(position, 60)}>
                <FiPlus />
              </Icon>
            </div>
            {!flag && flagError && <p role="alert">{flagError}</p>}
            {!data?.annotation_revision || detail.error ? (
              <p>Flags unavailable</p>
            ) : (
              !flags.length && <p className="text-muted">Double-click the roll to flag a note.</p>
            )}
            {flags.map((f, i) => (
              <div className="row" key={[f.start, f.pitch, i].join("-")}>
                <Button
                  className="grow"
                  size="sm"
                  variant="secondary"
                  onPress={() => {
                    seek(f.start);
                    viewAt(windowAt(f.start, 5, duration));
                  }}
                >
                  {pitchName(f.pitch)} · {f.kind} · {clock(f.start, 1)}
                </Button>
                <Icon
                  label="Delete flag"
                  press={() => store(flags.filter((item) => item !== f))}
                  disabled={!editable}
                >
                  <FiTrash2 />
                </Icon>
              </div>
            ))}
          </section>
        </aside>
      </div>
      {exporting && (
        <Export id={id} {...exporting} selection={selection} close={() => setExport(undefined)} />
      )}
      {flag && (
        <FlagDialog
          flag={flag}
          edit={edit}
          save={() => store([...flags, flag])}
          duration={duration}
          editable={editable}
          saving={saving}
          flagError={flagError}
        />
      )}
    </>
  );
}
