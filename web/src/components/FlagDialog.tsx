import { Button } from "@heroui/react";
import { type Flag, labels, models, pitchName } from "@/lib/music";
import { Dialog } from "./Controls";

type Props = {
  flag: Flag;
  edit: (flag?: Flag) => void;
  save: () => void;
  duration: number;
  editable: boolean;
  saving: boolean;
  flagError: string;
};

export function FlagDialog({ flag, edit, save, duration, editable, saving, flagError }: Props) {
  return (
    <Dialog title="Flag a note" close={() => edit(undefined)}>
      <label>
        Model
        <select
          disabled={saving}
          value={flag.model}
          onChange={(e) => edit({ ...flag, model: e.target.value })}
        >
          {models.map((m) => (
            <option key={m} value={m}>
              {labels[m]}
            </option>
          ))}
        </select>
      </label>
      <label>
        Issue
        <select
          disabled={saving}
          value={flag.kind}
          onChange={(e) => edit({ ...flag, kind: e.target.value as Flag["kind"] })}
        >
          <option value="incorrect">Incorrect note</option>
          <option value="missing">Missing note</option>
        </select>
      </label>
      <label>
        Pitch
        <select
          disabled={saving}
          value={flag.pitch}
          onChange={(e) => edit({ ...flag, pitch: Number(e.target.value) })}
        >
          {Array.from({ length: 88 }, (_, i) => i + 21).map((p) => (
            <option key={p} value={p}>
              {pitchName(p)} · {p}
            </option>
          ))}
        </select>
      </label>
      <div className="row">
        {(["start", "end"] as const).map((k) => (
          <label key={k}>
            {k} (s)
            <input
              disabled={saving}
              type="number"
              step=".001"
              min="0"
              max={duration}
              value={Number(flag[k].toFixed(4))}
              onChange={(e) => edit({ ...flag, [k]: Number(e.target.value) })}
            />
          </label>
        ))}
      </div>
      <label>
        Comment
        <textarea
          disabled={saving}
          rows={2}
          value={flag.text}
          onChange={(e) => edit({ ...flag, text: e.target.value })}
        />
      </label>
      {flagError && <p role="alert">{flagError}</p>}
      <Button
        isDisabled={!editable || flag.start < 0 || flag.end <= flag.start || flag.end > duration}
        onPress={save}
      >
        Save flag
      </Button>
    </Dialog>
  );
}
