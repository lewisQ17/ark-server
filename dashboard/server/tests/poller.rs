//! The poller on a paused clock: fast while somebody watches, slow otherwise, quiet while the VM is off.

use std::collections::HashMap;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering::SeqCst};

use ark_dashboard::config::Config;
use ark_dashboard::exec::{Exec, ExecOut, ShellOpts};
use ark_dashboard::fake::FakeVm;
use ark_dashboard::server::{AppState, app};
use async_trait::async_trait;
use axum::body::Body;
use axum::http::Request;
use serde_json::Value;
use tokio::time::{Duration, Instant, sleep};
use tower::ServiceExt;

struct Probe {
    vm: FakeVm,
    rounds: AtomicUsize,
    guest: AtomicUsize,
    off: AtomicBool,
    slow: AtomicBool,
}

#[async_trait]
impl Exec for Probe {
    async fn guest_shell(&self, script: &str, opts: ShellOpts) -> Result<ExecOut, String> {
        self.guest.fetch_add(1, SeqCst);
        self.vm.guest_shell(script, opts).await
    }
    async fn guest_exec(&self, args: &[&str], opts: ShellOpts) -> Result<ExecOut, String> {
        self.guest.fetch_add(1, SeqCst);
        self.vm.guest_exec(args, opts).await
    }
    async fn vm_status(&self) -> Result<Value, String> {
        self.rounds.fetch_add(1, SeqCst);
        if self.slow.load(SeqCst) {
            sleep(Duration::from_secs(20)).await;
        }
        let mut s = self.vm.vm_status().await?;
        if self.off.load(SeqCst) {
            s["status"] = "stopped".into();
        }
        Ok(s)
    }
    async fn rrddata(&self) -> Result<Vec<Value>, String> {
        self.vm.rrddata().await
    }
    async fn vm_power(&self, action: &str) -> Result<(), String> {
        self.vm.vm_power(action).await
    }
}

async fn started() -> (Arc<AppState>, Arc<Probe>) {
    let env: HashMap<&str, &str> = [
        ("ARK_EXEC_MODE", "fake"),
        ("DASH_AUTH_DISABLED", "1"),
        ("ARK_FRONTEND_DIR", "/nonexistent"),
    ]
    .into();
    let cfg = Config::from_env(&|k| env.get(k).map(|v| (*v).to_string())).expect("config");
    let probe = Arc::new(Probe {
        vm: FakeVm::new(false),
        rounds: AtomicUsize::new(0),
        guest: AtomicUsize::new(0),
        off: AtomicBool::new(false),
        slow: AtomicBool::new(false),
    });
    let st = AppState::new(cfg, probe.clone());
    st.refresh().await;
    let poller = st.clone();
    tokio::spawn(async move { poller.poll().await });
    probe.rounds.store(0, SeqCst);
    (st, probe)
}

async fn state(st: &Arc<AppState>, background: bool) -> Value {
    let mut b = Request::builder().uri("/api/state");
    if background {
        b = b.header("X-Achtergrond", "1");
    }
    let r = app(st.clone())
        .oneshot(b.body(Body::empty()).expect("request"))
        .await
        .expect("response");
    let bytes = axum::body::to_bytes(r.into_body(), usize::MAX)
        .await
        .expect("body");
    serde_json::from_slice(&bytes).expect("json")
}

async fn watch_for(st: &Arc<AppState>, secs: u64, background: bool) {
    for _ in 0..secs / 4 {
        state(st, background).await;
        sleep(Duration::from_secs(4)).await;
    }
}

fn points(v: &Value) -> usize {
    v["instances"][0]["hist"]["cpu"]
        .as_array()
        .expect("cpu")
        .len()
}

#[tokio::test(start_paused = true)]
async fn without_a_viewer_it_polls_every_300_s() {
    let (_st, p) = started().await;
    sleep(Duration::from_secs(3601)).await;
    assert_eq!(p.rounds.load(SeqCst), 12);
}

#[tokio::test(start_paused = true)]
async fn with_a_viewer_it_polls_every_6_s_and_slows_down_afterwards() {
    let (st, p) = started().await;
    watch_for(&st, 600, false).await;
    let fast = p.rounds.load(SeqCst);
    assert!((98..=101).contains(&fast), "{fast}");
    // the graph keeps its 44 points (264 s)
    assert_eq!(points(&state(&st, false).await), 44);
    sleep(Duration::from_secs(3600)).await;
    let after = p.rounds.load(SeqCst) - fast;
    assert!((20..=24).contains(&after), "{after}");
    // old points do not linger in the graph
    assert_eq!(points(&state(&st, true).await), 1);
}

#[tokio::test(start_paused = true)]
async fn background_requests_do_not_count() {
    let (st, p) = started().await;
    watch_for(&st, 1204, true).await;
    assert_eq!(p.rounds.load(SeqCst), 4);
}

#[tokio::test(start_paused = true)]
async fn the_first_viewer_after_a_quiet_spell_gets_a_fresh_round() {
    let (st, p) = started().await;
    sleep(Duration::from_secs(200)).await;
    assert_eq!(p.rounds.load(SeqCst), 0);
    let t = Instant::now();
    state(&st, false).await;
    assert_eq!(p.rounds.load(SeqCst), 1, "answered after a new round");
    assert!(t.elapsed() < Duration::from_millis(100));
}

#[tokio::test(start_paused = true)]
async fn a_slow_round_holds_the_viewer_at_most_2500_ms_and_keeps_the_real_time() {
    let (st, p) = started().await;
    let before = state(&st, true).await["updatedAt"].clone();
    p.slow.store(true, SeqCst);
    sleep(Duration::from_secs(200)).await;
    let t = Instant::now();
    let v = state(&st, false).await;
    assert_eq!(t.elapsed().as_millis(), 2500);
    assert_eq!(v["updatedAt"], before);
}

#[tokio::test(start_paused = true)]
async fn a_stopped_vm_is_left_alone() {
    let (st, p) = started().await;
    p.off.store(true, SeqCst);
    p.guest.store(0, SeqCst);
    watch_for(&st, 120, false).await;
    assert_eq!(p.guest.load(SeqCst), 0, "no guest calls while off");
    let v = state(&st, false).await;
    assert_eq!(v["host"]["vmStatus"], "stopped");
    assert_eq!(v["host"]["netin"], 0, "no old rrd figures");
    let worlds = v["instances"].as_array().expect("instances");
    assert_eq!(worlds.len(), 2);
    assert!(worlds.iter().all(|w| w["status"] == "stopped"));
    p.off.store(false, SeqCst);
    watch_for(&st, 12, false).await;
    assert!(p.guest.load(SeqCst) > 0);
    let v = state(&st, false).await;
    let worlds = v["instances"].as_array().expect("instances");
    assert!(worlds.iter().any(|w| w["status"] == "running"));
}
