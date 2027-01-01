import { type UseQueryResult, useQueryClient } from "@tanstack/react-query";
import { useState } from "react";
import { saveFlags } from "@/lib/flags";
import { api, base, type Detail, type Flag } from "@/lib/music";

export function useAnnotations(id: string, detail: UseQueryResult<Detail>) {
  const client = useQueryClient();
  const [flag, edit] = useState<Flag>();
  const [saving, save] = useState(false);
  const [flagError, flagFailed] = useState("");
  const revision = detail.data?.annotation_revision;
  const editable = !!revision && !detail.error && !saving;
  const flags = detail.data?.annotations ?? [];

  function start(draft: Flag) {
    if (!editable) return;
    flagFailed("");
    edit(draft);
  }
  async function store(items: Flag[]) {
    if (!editable) return;
    save(true);
    flagFailed("");
    try {
      const saved = await saveFlags(
        items,
        revision,
        (request) => api(`${base(id)}/annotations`, request),
        () => detail.refetch({ cancelRefetch: false }),
      );
      client.setQueryData<Detail>(["clip", id], (current) => current && { ...current, ...saved });
      edit(undefined);
    } catch (e) {
      flagFailed(e instanceof Error ? e.message : "Could not save flags");
    } finally {
      save(false);
    }
  }
  return { flag, edit, saving, editable, flags, flagError, start, store };
}
