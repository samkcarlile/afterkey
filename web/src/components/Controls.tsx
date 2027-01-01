import { Button, Modal } from "@heroui/react";
import type { ReactNode } from "react";
import { useState } from "react";
import { FiDownload, FiSettings } from "react-icons/fi";
import {
  base,
  clock,
  labels,
  type Model,
  models,
  type Result,
  type Span,
  type Specs,
} from "@/lib/music";

export function Icon({
  children,
  label,
  press,
  active,
  disabled,
}: {
  children: ReactNode;
  label: string;
  press: () => void;
  active?: boolean;
  disabled?: boolean;
}) {
  return (
    <span title={label}>
      <Button
        variant="ghost"
        isIconOnly
        size="sm"
        aria-label={label}
        onPress={press}
        isDisabled={disabled}
        className={active ? "lit" : ""}
      >
        {children}
      </Button>
    </span>
  );
}

export function Dialog({
  title,
  close,
  children,
}: {
  title: string;
  close: () => void;
  children: ReactNode;
}) {
  return (
    <Modal.Backdrop
      isOpen
      onOpenChange={(open) => {
        if (!open) close();
      }}
    >
      <Modal.Container>
        <Modal.Dialog>
          <Modal.CloseTrigger />
          <Modal.Header>
            <Modal.Heading>{title}</Modal.Heading>
          </Modal.Header>
          <Modal.Body className="grid gap-4 text-sm pb-3">{children}</Modal.Body>
        </Modal.Dialog>
      </Modal.Container>
    </Modal.Backdrop>
  );
}
export type Results = Partial<Record<Model, Result>>;
export function Export({
  id,
  selection,
  results,
  close,
  initial,
}: {
  id: string;
  selection: Span | null;
  results: Results;
  close: () => void;
  initial: Model;
}) {
  const [model, set] = useState(initial);
  const [region, toggle] = useState(Boolean(selection));
  const url =
    base(id) +
    "/midi/" +
    results[model]?.id +
    (region && selection ? `?start=${selection.start}&end=${selection.end}` : "");
  return (
    <Dialog title="Export MIDI" close={close}>
      <label>
        Transcription
        <select value={model} onChange={(e) => set(e.target.value as Model)}>
          {models.map(
            (m) =>
              results[m] && (
                <option key={m} value={m}>
                  {labels[m]} · {configLabel(results[m])} · {results[m].id.slice(0, 6)}
                </option>
              ),
          )}
        </select>
      </label>
      <label>
        Range
        <select value={region ? "part" : "all"} onChange={(e) => toggle(e.target.value === "part")}>
          <option value="all">Entire clip</option>
          {selection && (
            <option value="part">
              Selection · {clock(selection.start)} – {clock(selection.end)}
            </option>
          )}
        </select>
      </label>
      <a className="download" href={url} download>
        <FiDownload /> Download MIDI
      </a>
    </Dialog>
  );
}

function configLabel(r: Result) {
  const changes = Object.entries(r.requested ?? {}).flatMap(([key, value]) => {
    if (key === "checkpoint") return [];
    if (key === "finger_release") return value ? ["key-up"] : ["pedal"];
    if (key === "onset_threshold") return [`onset ${value}`];
    if (key === "interval_bias") return [`bias ${Number(value) > 0 ? "+" : ""}${value}`];
    return [`${key.replaceAll("_", " ")} ${value}`];
  });
  return [
    r.current_default ? "Current default" : "Saved",
    r.config?.checkpoint ?? r.requested?.checkpoint,
    ...changes,
  ]
    .filter(Boolean)
    .join(" · ");
}

export function ModelPanel({
  results,
  specs,
  history,
  onPick,
  onRun,
  onRepair,
  missing,
  busy,
}: {
  results: Results;
  specs: Specs;
  history: Result[];
  onPick: (m: Model, r: Result) => void;
  onRepair: (id: string) => void;
  missing: Model[];
  onRun: (body: Record<string, unknown>) => void;
  busy: boolean;
}) {
  const [target, setTarget] = useState<Model>();
  const [options, update] = useState({ kasper: "{}", transkun: "{}" });
  const [error, fail] = useState("");
  function run(keys: readonly Model[]) {
    try {
      const configs = Object.fromEntries(keys.map((m) => [m, JSON.parse(options[m])]));
      onRun(configs);
      setTarget(undefined);
    } catch {
      fail("Enter valid JSON overrides.");
    }
  }
  return (
    <>
      <div className="row justify-between">
        <h2>Transcription</h2>
        {models.length > 1 && (
          <Button variant="secondary" size="sm" isDisabled={busy} onPress={() => run(models)}>
            Run both
          </Button>
        )}
      </div>
      {models.map((m, i) => {
        const r = results[m];
        const list = history.filter((a) => a.model === m);
        return (
          <div key={m} className={`model ${m}`}>
            <div className="row">
              <span className="letter">{i ? "B" : "A"}</span>
              <strong>{labels[m]}</strong>
              <span className="grow" />
              <Icon
                label={`Configure ${labels[m]}`}
                press={() => {
                  fail("");
                  setTarget(m);
                }}
              >
                <FiSettings />
              </Icon>
              <Button variant="outline" size="sm" isDisabled={busy} onPress={() => run([m])}>
                Run
              </Button>
            </div>
            {missing.includes(m) && <p role="alert">Linked {labels[m]} version unavailable</p>}
            {list.length > 0 && (
              <select
                aria-label={`${labels[m]} result`}
                value={r?.id ?? ""}
                onChange={(e) => {
                  const item = list.find((a) => a.id === e.target.value);
                  if (item) onPick(m, item);
                }}
              >
                {!r && (
                  <option value="" disabled>
                    Choose a saved result
                  </option>
                )}
                {list.map((a) => (
                  <option key={a.id} value={a.id}>
                    {configLabel(a)}
                    {list.length > 1 ? ` · ${a.id.slice(0, 6)}` : ""}
                  </option>
                ))}
              </select>
            )}
            {r ? (
              <>
                {!r.audio_available && (
                  <div className="row">
                    <small>MIDI only</small>
                    <Button
                      size="sm"
                      variant="ghost"
                      isDisabled={busy}
                      onPress={() => onRepair(r.id)}
                    >
                      Rebuild audio
                    </Button>
                  </div>
                )}
                <div className="stats">
                  <div>
                    <b>{r.notes.length}</b>Notes
                  </div>
                  <div>
                    <b>{r.seconds?.toFixed(1) ?? "—"}s</b>Inference
                  </div>
                  <div title="Peak worker RSS">
                    <b>
                      {r.peak_worker_rss_mb ? (r.peak_worker_rss_mb / 1024).toFixed(1) : "—"} GB
                    </b>
                    Peak RAM
                  </div>
                </div>
              </>
            ) : (
              <p className="text-muted">{list.length ? "No result selected" : "No result yet"}</p>
            )}
            {options[m] !== "{}" && <small>Custom settings for next run</small>}
          </div>
        );
      })}
      {target && (
        <Dialog title={`${labels[target]} settings`} close={() => setTarget(undefined)}>
          <p className="text-muted">{specs[target].description}</p>
          {results[target] && (
            <details>
              <summary>
                Current result · {results[target].version?.slice(0, 13) ?? "unknown"}
              </summary>
              <pre>
                {`${results[target].version ?? "Unknown version"}\n${JSON.stringify(results[target].config ?? {}, null, 2)}`}
              </pre>
            </details>
          )}
          <details>
            <summary>Defaults · {specs[target].checkpoints.join(" / ")}</summary>
            <pre>{JSON.stringify(specs[target].defaults, null, 2)}</pre>
          </details>
          <label>
            Next run · JSON overrides
            <textarea
              rows={5}
              value={options[target]}
              onChange={(e) => update({ ...options, [target]: e.target.value })}
            />
          </label>
          <div className="row flex-wrap">
            {specs[target].checkpoints.map((c) => (
              <Button
                key={c}
                size="sm"
                variant="secondary"
                onPress={() =>
                  update({ ...options, [target]: JSON.stringify({ checkpoint: c }, null, 2) })
                }
              >
                {c}
              </Button>
            ))}
            <Button
              size="sm"
              variant="ghost"
              onPress={() => update({ ...options, [target]: "{}" })}
            >
              Reset
            </Button>
          </div>
          {error && <p role="alert">{error}</p>}
          <Button isDisabled={busy} onPress={() => run([target])}>
            Run {labels[target]}
          </Button>
        </Dialog>
      )}
    </>
  );
}
export function Help({ close }: { close: () => void }) {
  return (
    <Dialog title="Keyboard & gestures" close={close}>
      {Object.entries({
        Space: "Play / pause",
        ...(models.length > 1
          ? {
              "1 · 2 · 3": "Original audio / Kasper MIDI / Transkun MIDI",
              "[ · ]": "Previous / next disagreement",
            }
          : { "1 · 2": "Original audio / Kasper MIDI" }),
        X: "Switch original and last MIDI source",
        "← · →": "Seek 1 second (Shift for 5)",
        L: "Loop selection or whole clip",
        Esc: "Clear selection and loop",
        "− · +": "Zoom out / in",
        "0": "Fit clip",
        F: "Flag at cursor",

        Drag: "Select range or move an edge",
        "Double click": "Flag a pitch on the roll",
        Scroll: "Zoom at pointer, Shift to pan",
      }).map(([k, v]) => (
        <div key={k} className="flex justify-between">
          <kbd>{k}</kbd>
          {v}
        </div>
      ))}
    </Dialog>
  );
}
