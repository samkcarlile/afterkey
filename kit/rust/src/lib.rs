//! Narrow synchronous ABI. Compile the pinned WAV reader, stitcher and decoder
//! directly, without Python bindings, upstream edits or a vendored source copy.
#[allow(dead_code)]
#[path = "../../../adapters/kasper/upstream/rust-plugins/src/common.rs"]
mod common;
#[allow(dead_code)]
#[path = "../../../adapters/kasper/upstream/rust-plugins/src/distractor.rs"]
mod distractor;

use common::{decode_packed_events, try_stitch_probs_with_starts, DecodeConfig, PACKED_HEAD_DIM};
use distractor::{read_plain_wav, ClipAudio};
use half::f16;
use ndarray::{s, Array2, Array3};
use std::ffi::{c_char, c_void, CStr};
use std::path::Path;
use std::process::Command;

const WINDOW: usize = 80000;
const HOP: usize = 72000;
const FRAME: usize = 320;
const WIDTH: usize = 531;

fn audio(wav: &Path, ffmpeg: Option<&Path>) -> Option<Vec<u16>> {
    let mono = match read_plain_wav(wav, 16000) {
        Ok(ClipAudio::Mono(samples)) => samples,
        Ok(ClipAudio::Stereo(..)) => return None,
        // The upstream native reader has a size cap. Like modelutil,
        // fall back to FFmpeg's mono resampler for long recordings.
        Err(_) => {
            let output = Command::new(ffmpeg?)
                .args([
                    "-nostdin",
                    "-v",
                    "error",
                    "-protocol_whitelist",
                    "file",
                    "-i",
                ])
                .arg(wav)
                .args(["-ac", "1", "-ar", "16000", "-f", "f32le", "pipe:1"])
                .output()
                .ok()?;
            if !output.status.success() || output.stdout.len() % 4 != 0 {
                return None;
            }
            output
                .stdout
                .chunks_exact(4)
                .map(|b| f32::from_le_bytes(b.try_into().unwrap()))
                .collect()
        }
    };
    normalize(&mono)
}

// Match modelutil's shared stereo gain for duplicated mono. Preserve quiet
// signals below the peak gate and quantize to binary16 only after scaling.
fn normalize(mono: &[f32]) -> Option<Vec<u16>> {
    if mono.is_empty() || mono.iter().any(|v| !v.is_finite()) {
        return None;
    }
    let peak = mono.iter().map(|x| x.abs()).fold(0.0, f32::max);
    let gain = if peak > 0.05 {
        let n = mono.len() as f64;
        let power = mono.iter().map(|&x| (x as f64).powi(2) / n).sum::<f64>();
        (1.0 / power).sqrt()
    } else {
        1.0
    };
    Some(
        mono.iter()
            .map(|&x| f16::from_f64(x as f64 * gain).to_bits())
            .collect(),
    )
}

type Predict = extern "C" fn(*mut c_void, usize, usize, *const u16, *mut f32) -> bool;
type Emit = extern "C" fn(*mut c_void, u8, f64, f64, u8);

fn member(
    samples: &[u16],
    index: usize,
    context: *mut c_void,
    predict: Predict,
) -> Option<Array2<f32>> {
    let count = samples.len().saturating_sub(WINDOW).div_ceil(HOP) + 1;
    let starts: Vec<_> = (0..count).map(|i| i * (HOP / FRAME)).collect();
    let frames = ((samples.len() + FRAME / 2) / FRAME).max(1);
    let mut output = Array3::<f32>::zeros((count, WINDOW / FRAME, WIDTH));
    let mut input = vec![0u16; WINDOW * 2];
    for (i, mut window) in output.outer_iter_mut().enumerate() {
        let start = i * HOP;
        let chunk = &samples[start..samples.len().min(start + WINDOW)];
        for channel in input.chunks_exact_mut(WINDOW) {
            channel[..chunk.len()].copy_from_slice(chunk);
            channel[chunk.len()..].fill(0);
        }
        if !predict(
            context,
            index * count + i,
            2 * count,
            input.as_ptr(),
            window.as_mut_ptr(),
        ) || !window.iter().all(|x| (0.0..=1.0).contains(x))
        {
            return None;
        }
    }
    try_stitch_probs_with_starts(&output.view(), &starts, Some(frames)).ok()
}

/// # Safety
/// Paths must be NUL-terminated UTF-8 (ffmpeg may be null). Callbacks borrow
/// context only during this call. Each prediction reads 2×80000 half bit
/// patterns and fills 250×531 packed floats, both row-major.
#[no_mangle]
pub unsafe extern "C" fn afterkey_kasper_v1(
    wav: *const c_char,
    ffmpeg: *const c_char,
    context: *mut c_void,
    predict: Predict,
    emit: Emit,
) -> i32 {
    std::panic::catch_unwind(|| {
        let Ok(path) = CStr::from_ptr(wav).to_str() else {
            return 1;
        };
        let fallback = if ffmpeg.is_null() {
            None
        } else {
            CStr::from_ptr(ffmpeg).to_str().ok().map(Path::new)
        };
        let Some(samples) = audio(Path::new(path), fallback) else {
            return 1;
        };
        let Some(mut mean) = member(&samples, 0, context, predict) else {
            return 2;
        };
        let Some(second) = member(&samples, 1, context, predict) else {
            return 2;
        };
        mean.zip_mut_with(&second, |a, b| *a = (*a + b) * 0.5);
        drop(second);
        // The acoustic preset consumes the first five heads including pedal.
        let packed = mean.slice(s![.., ..PACKED_HEAD_DIM]);
        let Some(events) = decode_packed_events(&packed, &DecodeConfig::default()) else {
            return 3;
        };
        for n in events.notes {
            // Python converts velocity_norm to double before MIDI rounding.
            let velocity = (f64::from(n.velocity_norm) * 127.0)
                .round()
                .clamp(1.0, 127.0) as u8;
            emit(
                context,
                n.key + 21,
                n.onset_time_frames * 0.02,
                n.offset_time_frames * 0.02,
                velocity,
            );
        }
        0
    })
    .unwrap_or(4)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn quiet_gate_and_shared_gain() {
        assert_eq!(normalize(&[]), None);
        assert_eq!(normalize(&[f32::NAN]), None);
        assert_eq!(
            normalize(&[0.05]),
            Some(vec![f16::from_f32(0.05).to_bits()])
        );
        assert_eq!(
            normalize(&[-0.1, 0.1]),
            Some(vec![f16::NEG_ONE.to_bits(), f16::ONE.to_bits()])
        );
    }

    #[test]
    fn tail_padding_stitch_and_frame_rounding() {
        // A little over 5s. The second window starts at 4.5s and needs
        // right padding. Its first 25 predictions linearly blend with s42's
        // previous window, then contribute one frame for the 10ms tail.
        let samples = vec![f16::ONE.to_bits(); WINDOW + FRAME / 2];
        extern "C" fn fake(
            _: *mut c_void,
            i: usize,
            count: usize,
            input: *const u16,
            output: *mut f32,
        ) -> bool {
            let stereo = unsafe { std::slice::from_raw_parts(input, WINDOW * 2) };
            let valid = if i == 0 {
                WINDOW
            } else {
                WINDOW - HOP + FRAME / 2
            };
            if count != 4
                || stereo[..WINDOW] != stereo[WINDOW..]
                || !stereo[..valid].iter().all(|&x| x == f16::ONE.to_bits())
                || !stereo[valid..WINDOW].iter().all(|&x| x == 0)
            {
                return false;
            }
            unsafe { std::slice::from_raw_parts_mut(output, 250 * WIDTH) }.fill(i as f32);
            true
        }
        let probs = member(&samples, 0, std::ptr::null_mut(), fake).unwrap();
        assert_eq!(probs.dim(), (251, WIDTH));
        assert_eq!(probs[(225, 0)], 0.0);
        assert_eq!(probs[(235, WIDTH - 1)], 0.4);
        assert_eq!(probs[(250, 0)], 1.0);
    }

    #[test]
    fn stop_on_cancel_or_invalid_prediction() {
        extern "C" fn fake(
            _: *mut c_void,
            i: usize,
            _: usize,
            _: *const u16,
            output: *mut f32,
        ) -> bool {
            unsafe {
                *output = f32::NAN;
            }
            i == 0
        }
        for index in 0..2 {
            assert!(member(&[0], index, std::ptr::null_mut(), fake).is_none());
        }
    }
}
