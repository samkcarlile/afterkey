# Local API v1

The Python research workbench uses this API. The native menu bar calls [AfterkeyKit](../kit/README.md) directly.

Use same-origin `/api` in the browser or `http://127.0.0.1:18746/api` locally.
All routes below are relative to that prefix. IDs are opaque strings. Keep
collection data local. HTTP failures include `detail` (a string or validation errors).

## Identify the service

Before uploading, check `GET /health`. Require service `afterkey`, API major 1,
`ready: true` and a collection ID matching the trimmed contents of
`collection_id` in the intended store. The ID persists across server restarts.
Readiness describes the service and collection. Workers start on demand.
This check distinguishes local installations and does not authenticate callers.

## Import and request work

- `GET /models` returns a map keyed by model with defaults, description and checkpoints.
- `POST /clips` accepts multipart field `file` containing bytes and a basename.
  Returns a Clip. Reimporting identical bytes retains the original name and ID.
- `POST /clips/{id}/run` accepts `{"configs":{"kasper":{}}}` for Kasper alone.
  The workbench can also send `{"configs":{"kasper":{},"transkun":{}}}`.
  Omit unwanted models. Empty overrides use adapter defaults. The response
  is `{"job":"…"}`. Concurrent identical requests share a job. Different model
  sets have separate jobs and share matching work.
- `GET /jobs/{job}` returns `status` (running, done or error), `message` for
  display, `stage` (queued, processing, rendering, done or error) and `results`,
  a map from model to exact result ID. Poll only while running. A complete
  cache hit is done on the first poll. Jobs are in memory and can return 404
  after restart. Resubmit the same request to reconcile or retry.
  On error, check results for completed models and MIDI saved before an audio
  render failed. A retry can rebuild missing artifacts from predictions.
- `GET /recents` returns at most ten full recordings sorted by descending
  `last_used` (Unix seconds). Upload and run requests update recency separately
  from provenance. Each row includes id, name, duration in seconds and a
  `results` map for current default settings with MIDI. Each entry includes
  id, note_count and audio_available. An absent Kasper entry can be requested
  even if Transkun is present. Zero notes is a valid result.

## Collection and playback

- `GET /clips` returns clips newest first. A Clip includes id, name, duration,
  kind (real or synthetic) and start. New clips include full_recording.
- `GET /clips/{id}` adds results (newest first) and annotations. Select a
  result by the ID from the job or recent row. Each result includes id, model,
  notes, requested overrides, resolved config, seconds, peak_worker_rss_mb
  and version. Notes have pitch, start, end and velocity. Times are seconds
  relative to the clip.
- `PUT /clips/{id}/annotations` replaces and returns the array of annotations.
  Each has pitch, start, end, text, model and kind (missing or incorrect).
- `GET /clips/{id}/audio/{original or result ID}` serves WAV.
- `GET /clips/{id}/midi/{result ID}?start=0&end=5` serves MIDI.
  Both range parameters are optional. Omit both for the complete file.

## Isolated development

Set `PIANO_LAB_DATA` to an absolute scratch directory before starting the API
or CLI. The default is the checkout's ignored `.lab`. Instrument samples and
adapter environments, weights and adapter-level caches stay in their usual
locations. Use synthetic audio for shared examples.

## Example responses

These examples use an illustrative collection ID and a synthetic six-second
repeat passage uploaded as a recording. The result IDs below came from the
two installed adapters in the Phase 1 API check.

`GET /health`

```json
{"service":"afterkey","api_major":1,"collection_id":"00000000000000000000000000000001","ready":true}
```

`POST /clips/{id}/run` with both default configurations

```json
{"job":"c61129922f484cb9ad729f2d6643ef73"}
```

`GET /jobs/c61129922f484cb9ad729f2d6643ef73`

```json
{
  "status": "done",
  "stage": "done",
  "message": "Ready",
  "results": {
    "kasper": "18fff14452b3567550be3d6e36f91ddd3423845c9b2997bf6d48a2c3da36b47b",
    "transkun": "cde4f1bb713049b6360bdf57a72a67c6a1de834de7e0ca4baf2854b3a57cf77c"
  }
}
```

`GET /recents`

```json
[
  {
    "id": "a37c4b4e2f4ff1c6510a",
    "name": "repeats.wav",
    "duration": 6.0,
    "last_used": 1798795439.320853,
    "results": {
      "kasper": {
        "id": "18fff14452b3567550be3d6e36f91ddd3423845c9b2997bf6d48a2c3da36b47b",
        "note_count": 40,
        "audio_available": true
      },
      "transkun": {
        "id": "cde4f1bb713049b6360bdf57a72a67c6a1de834de7e0ca4baf2854b3a57cf77c",
        "note_count": 40,
        "audio_available": true
      }
    }
  }
]
```
