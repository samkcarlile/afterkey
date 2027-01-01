import { Button, Spinner } from "@heroui/react";
import { useQuery } from "@tanstack/react-query";
import { useEffect, useRef, useState } from "react";
import { FiActivity, FiChevronDown, FiHelpCircle, FiMusic, FiUpload } from "react-icons/fi";
import { Help, Icon } from "@/components/Controls";
import { api, type Clip, clock, type Specs } from "@/lib/music";
import { recording, sessionLink } from "@/lib/session";

import { Session } from "./Session";
import { useRecordingImport } from "./useRecordingImport";

const message = (e: unknown) => (e instanceof Error ? e.message : "Unexpected error");
export function App() {
  const clips = useQuery({ queryKey: ["clips"], queryFn: () => api<Clip[]>("/api/clips") });
  const specs = useQuery({ queryKey: ["models"], queryFn: () => api<Specs>("/api/models") });
  const [selected, choose] = useState(() => new URLSearchParams(location.search).get("clip"));
  const [remembered] = useState(() => localStorage.getItem("clip"));
  const explicit = selected !== null;
  const clip = recording(clips.data, selected ?? remembered, explicit);
  useEffect(() => {
    if (!explicit && clip) choose(clip.id);
  }, [clip, explicit]);
  const input = useRef<HTMLInputElement>(null);
  const [help, setHelp] = useState(false);
  const [drag, dragging] = useState(false);
  const browse = () => input.current?.click();
  function select(id: string) {
    if (id !== new URLSearchParams(location.search).get("clip"))
      history.replaceState(null, "", sessionLink(location.origin + location.pathname, id, {}));
    choose(id);
    localStorage.setItem("clip", id);
  }
  const { busy, error, upload } = useRecordingImport(
    () => clips.refetch({ throwOnError: true }),
    select,
  );
  return (
    <main
      onDragOver={(e) => {
        e.preventDefault();
        dragging(true);
      }}
      onDragLeave={(e) => {
        if (!e.currentTarget.contains(e.relatedTarget as Node)) dragging(false);
      }}
      onDrop={(e) => {
        e.preventDefault();
        dragging(false);
        void upload([...e.dataTransfer.files]);
      }}
    >
      <header className="row">
        <div className="brand row">
          <div className="logo">
            {[12, 21, 31, 19, 10].map((h) => (
              <i key={h} style={{ height: h }} />
            ))}
          </div>
          Keyframe
        </div>
        {clip && (
          <>
            <div className="picker row">
              <FiMusic />
              <span className="truncate">{clip.name}</span>
              <FiChevronDown />
              <select
                aria-label="Recording"
                value={clip.id}
                onChange={(e) => select(e.target.value)}
              >
                {clips.data?.map((c) => (
                  <option key={c.id} value={c.id}>
                    {c.name} · {clock(c.duration, 1)} · {c.kind}
                    {c.start ? ` @ ${clock(c.start)}` : ""}
                  </option>
                ))}
              </select>
            </div>
            <span className="tag">{clip.kind === "synthetic" ? "Synthetic" : "Recording"}</span>
          </>
        )}
        <span className="grow" />
        <input
          hidden
          multiple
          ref={input}
          type="file"
          accept="audio/*,.m4a,.mp4,.mov,.aif,.aiff,.opus"
          onChange={(e) => {
            void upload(Array.from(e.target.files ?? []));
            e.target.value = "";
          }}
        />
        <Button variant="secondary" onPress={browse} isDisabled={busy}>
          <FiUpload />
          Import audio
        </Button>
        <Icon label="Keyboard shortcuts" press={() => setHelp(true)}>
          <FiHelpCircle />
        </Icon>
      </header>
      {(error || clips.error || specs.error) && (
        <div role="alert">{error || message(clips.error || specs.error)}</div>
      )}
      {busy && (
        <div className="notice">
          <Spinner size="sm" /> Importing…
        </div>
      )}
      {clip && specs.data ? (
        <Session key={clip.id} clip={clip} specs={specs.data} />
      ) : clips.isLoading || specs.isLoading ? (
        <Spinner />
      ) : explicit ? (
        <section className="empty">
          <h1>Linked recording unavailable</h1>
          {clips.data?.[0] && (
            <Button
              onPress={() => {
                const first = clips.data?.[0];
                if (first) select(first.id);
              }}
            >
              Open library
            </Button>
          )}
        </section>
      ) : (
        <section className="empty">
          <FiActivity size={48} />
          <h1>Compare piano transcriptions</h1>
          <p>Drop a recording here to begin. Audio stays on this Mac.</p>
          <Button onPress={browse}>
            <FiUpload />
            Import audio
          </Button>
        </section>
      )}
      {drag && <div className="drop">Drop to import audio</div>}
      {help && <Help close={() => setHelp(false)} />}
    </main>
  );
}
