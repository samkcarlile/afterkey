import { useState } from "react";
import { api, type Clip } from "@/lib/music";
import { importBatch } from "@/lib/session";
export function useRecordingImport(refresh: () => Promise<unknown>, select: (id: string) => void) {
  const [busy, wait] = useState(false);
  const [error, fail] = useState("");
  async function upload(files: File[]) {
    if (!files.length || busy) return;
    wait(true);
    fail("");
    try {
      const errors = await importBatch(files, async (file) => {
        const body = new FormData();
        body.append("file", file);
        const data = await api<Clip>("/api/clips", { method: "POST", body });
        await refresh();
        select(data.id);
      });
      fail(errors.join(" · "));
    } finally {
      wait(false);
    }
  }
  return { busy, error, upload };
}
