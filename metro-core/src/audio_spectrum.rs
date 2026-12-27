use crate::sys;
use std::f64::consts::PI;
use std::io::{self, Read, Write};
use std::process::{Command, Stdio};
use std::sync::atomic::Ordering;

const NUM_BANDS: usize = 28;
const FFT_SIZE: usize = 512;
const HOP_SAMPLES: usize = 512;
const SAMPLE_RATE: usize = 16000;

struct FftTables {
    hann: [f64; FFT_SIZE],
    bitrev: [usize; FFT_SIZE],
    twiddles: Vec<Vec<(f64, f64)>>,
    band_ranges: [(usize, usize, f64); NUM_BANDS],
}

impl FftTables {
    fn new() -> Self {
        let mut hann = [0.0f64; FFT_SIZE];
        for (i, slot) in hann.iter_mut().enumerate() {
            *slot = 0.5 * (1.0 - (2.0 * PI * (i as f64) / ((FFT_SIZE - 1) as f64)).cos());
        }

        let bits = FFT_SIZE.trailing_zeros();
        let mut bitrev = [0usize; FFT_SIZE];
        for (i, slot) in bitrev.iter_mut().enumerate() {
            let mut r = 0usize;
            let mut x = i;
            for _ in 0..bits {
                r = (r << 1) | (x & 1);
                x >>= 1;
            }
            *slot = r;
        }

        let mut twiddles = Vec::new();
        let mut size = 2usize;
        while size <= FFT_SIZE {
            let half = size >> 1;
            let ang = -2.0 * PI / (size as f64);
            let mut tw = Vec::with_capacity(half);
            for k in 0..half {
                let a = ang * (k as f64);
                tw.push((a.cos(), a.sin()));
            }
            twiddles.push(tw);
            size <<= 1;
        }

        let min_bin: usize = 1;
        let max_bin: usize = FFT_SIZE / 2 - 1;
        let mut band_ranges = [(0usize, 0usize, 0.0f64); NUM_BANDS];
        let mut prev_end = min_bin;
        for (b, slot) in band_ranges.iter_mut().enumerate() {
            let ratio = (max_bin as f64) / (min_bin as f64);
            let f1 = (min_bin as f64) * ratio.powf(((b + 1) as f64) / (NUM_BANDS as f64));
            let i0 = prev_end;
            let i1 = (f1.round() as usize).min(max_bin + 1).max(i0 + 1);
            prev_end = if i1 < max_bin { i1 } else { max_bin };
            let tilt = 0.85 + ((b as f64) / (NUM_BANDS as f64)) * 1.9;
            *slot = (i0, i1, tilt);
        }

        Self {
            hann,
            bitrev,
            twiddles,
            band_ranges,
        }
    }

    fn compute_magnitudes(&self, samples: &[f64; FFT_SIZE], mags: &mut [f64; FFT_SIZE / 2]) {
        let mut re = [0.0f64; FFT_SIZE];
        let mut im = [0.0f64; FFT_SIZE];

        for i in 0..FFT_SIZE {
            let br = self.bitrev[i];
            re[i] = samples[br] * self.hann[br];
        }

        let mut size = 2usize;
        for tw in &self.twiddles {
            let half = size >> 1;
            let mut start = 0usize;
            while start < FFT_SIZE {
                for (k, &(wr, wi)) in tw.iter().enumerate().take(half) {
                    let u_idx = start + k;
                    let v_idx = u_idx + half;
                    let vr = re[v_idx];
                    let vi = im[v_idx];
                    let tr = wr * vr - wi * vi;
                    let ti = wr * vi + wi * vr;
                    let ur = re[u_idx];
                    let ui = im[u_idx];
                    re[u_idx] = ur + tr;
                    im[u_idx] = ui + ti;
                    re[v_idx] = ur - tr;
                    im[v_idx] = ui - ti;
                }
                start += size;
            }
            size <<= 1;
        }

        for i in 0..(FFT_SIZE / 2) {
            mags[i] = re[i].hypot(im[i]);
        }
    }
}

fn get_monitor_source() -> String {
    let res = sys::run_cmd("pactl", &["get-default-sink"], None, 2000);
    let sink = res.stdout.trim();
    if res.code == 0 && !sink.is_empty() {
        format!("{}.monitor", sink)
    } else {
        "@DEFAULT_MONITOR@".to_string()
    }
}

pub fn run() {
    sys::install_stop_handlers();
    let tables = FftTables::new();
    let monitor = get_monitor_source();

    let mut child = match Command::new("parec")
        .arg(format!("--device={}", monitor))
        .arg(format!("--rate={}", SAMPLE_RATE))
        .arg("--channels=1")
        .arg("--format=s16le")
        .arg("--latency-msec=25")
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
    {
        Ok(c) => c,
        Err(_) => return,
    };

    let child_pid = child.id();
    let mut reader = match child.stdout.take() {
        Some(s) => s,
        None => {
            let _ = child.kill();
            let _ = child.wait();
            return;
        }
    };

    let mut raw = [0u8; HOP_SAMPLES * 2];
    let mut samples = [0.0f64; FFT_SIZE];
    let mut mags = [0.0f64; FFT_SIZE / 2];
    let mut raw_bands = [0.0f64; NUM_BANDS];
    let mut smooth = [0.0f64; NUM_BANDS];
    let mut peak = 0.25f64;
    let inv = 1.0f64 / 32768.0;

    let mut stdout = io::stdout().lock();
    let mut line_buf = String::with_capacity(128);

    while !sys::STOP_REQUESTED.load(Ordering::SeqCst) {
        if reader.read_exact(&mut raw).is_err() {
            break;
        }

        for i in 0..FFT_SIZE {
            let s = i16::from_le_bytes([raw[i * 2], raw[i * 2 + 1]]);
            samples[i] = (s as f64) * inv;
        }

        tables.compute_magnitudes(&samples, &mut mags);

        let mut frame_max = 0.0f64;
        for b in 0..NUM_BANDS {
            let (i0, i1, tilt) = tables.band_ranges[b];
            let mut s = 0.0f64;
            for &m in &mags[i0..i1] {
                if m > s {
                    s = m;
                }
            }
            let val = (s * 5.5 * tilt).ln_1p();
            raw_bands[b] = val;
            if val > frame_max {
                frame_max = val;
            }
        }

        if frame_max > peak {
            peak = peak * 0.6 + frame_max * 0.4;
        } else {
            peak = (peak * 0.992).max(0.35);
        }

        line_buf.clear();
        for b in 0..NUM_BANDS {
            let norm = (raw_bands[b] / peak).min(1.0);
            let target = norm.powf(1.35) * 96.0;
            if target > smooth[b] {
                smooth[b] = smooth[b] * 0.25 + target * 0.75;
            } else {
                smooth[b] = smooth[b] * 0.68 + target * 0.32;
            }
            if b > 0 {
                line_buf.push(',');
            }
            use std::fmt::Write as _;
            let _ = write!(&mut line_buf, "{}", smooth[b].round() as i32);
        }
        line_buf.push('\n');

        if stdout.write_all(line_buf.as_bytes()).is_err() || stdout.flush().is_err() {
            break;
        }
    }

    sys::terminate_pid(child_pid);
    let _ = child.kill();
    let _ = child.wait();
}
