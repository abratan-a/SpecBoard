//! The agent's own and the way to it: `attach` starts the daemon when none runs and hands an
//! app's lines to it — the core's requests answered, what changed told to every app it holds; the
//! daemon stays when an app goes, is one for a home, is started again from a build of another file,
//! and is stopped and asked after from a shell.

use serde_json::{Value, json};
use std::io::{BufRead, BufReader, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::mpsc::{Receiver, RecvTimeoutError, channel};
use std::time::Duration;

/// The machine language the agent runs in: it says its own lines (the CLI, the log) in its
/// machine's, and the tests read them in Japanese.
const LANGUAGE: &str = "ja_JP.UTF-8";

const AGENT: &str = env!("CARGO_BIN_EXE_specboard-agent");

/// The longest a line from the daemon is waited for: more than `attach` waits for a daemon it
/// starts (10 s).
const LINE_WAIT: Duration = Duration::from_secs(30);

/// A home of its own for one test: its daemon stopped and the folder taken away when it goes,
/// whether the test passed or not.
struct Home(PathBuf);

impl std::ops::Deref for Home {
    type Target = Path;
    fn deref(&self) -> &Path {
        &self.0
    }
}

impl Drop for Home {
    fn drop(&mut self) {
        // Nothing here unwraps: it runs while a test that failed unwinds too.
        let _ = Command::new(AGENT)
            .arg("stop")
            .env("SPECBOARD_AGENT_HOME", &self.0)
            .env("LC_ALL", LANGUAGE)
            .env_remove("SPECBOARD_AGENT_BUILD")
            .stdin(Stdio::null())
            .output();
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

/// A home of its own for one test (short: a socket's path is held to about a hundred bytes).
fn home() -> Home {
    static N: AtomicUsize = AtomicUsize::new(0);
    let place = std::env::temp_dir().join(format!(
        "sba-{}-{}",
        std::process::id(),
        N.fetch_add(1, Ordering::SeqCst)
    ));
    let _ = std::fs::remove_dir_all(&place);
    std::fs::create_dir_all(&place).unwrap();
    // MCP at any port free: not the one the agents of the host listen at.
    std::fs::write(place.join("agent.json"), r#"{"mcpPort": 0}"#).unwrap();
    Home(place)
}

/// A shell's command on the agent of `home`, its exit code and what it printed.
fn run(exe: &Path, home: &Path, role: &str) -> (i32, String) {
    let out = Command::new(exe)
        .arg(role)
        .env("SPECBOARD_AGENT_HOME", home)
        .env("LC_ALL", LANGUAGE)
        .env_remove("SPECBOARD_AGENT_BUILD")
        .output()
        .unwrap();
    (
        out.status.code().unwrap_or(-1),
        String::from_utf8_lossy(&out.stdout).into_owned(),
    )
}

/// An app on `attach`: its lines read as they come (`lines`), so that one is waited for no longer
/// than `LINE_WAIT`.
struct App {
    child: Child,
    input: ChildStdin,
    lines: Receiver<String>,
    next: u64,
}

impl App {
    fn attach(exe: &Path, home: &Path, name: &str) -> (App, Value) {
        Self::attach_built(exe, home, name, "")
    }

    /// An app of the build `build` (the year to the minute; empty: a build of the agent's own).
    fn attach_built(exe: &Path, home: &Path, name: &str, build: &str) -> (App, Value) {
        let mut child = Command::new(exe)
            .arg("attach")
            .env("SPECBOARD_AGENT_HOME", home)
            .env("LC_ALL", LANGUAGE)
            .env("SPECBOARD_AGENT_BUILD", build)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .unwrap();
        let input = child.stdin.take().unwrap();
        let output = child.stdout.take().unwrap();
        let (sender, lines) = channel();
        std::thread::spawn(move || {
            for line in BufReader::new(output).lines() {
                let Ok(line) = line else { break };
                if sender.send(line).is_err() {
                    break;
                }
            }
        });
        let mut app = App {
            child,
            input,
            lines,
            next: 1,
        };
        app.send(&json!({"t": "hello", "client": name}));
        let ready = app.line();
        (app, ready)
    }

    /// A request of the core's, its answer and what was told meanwhile.
    fn core_told(&mut self, request: Value) -> (Value, Vec<Value>) {
        let id = self.next;
        self.next += 1;
        self.send(&json!({"t": "core", "id": id, "request": request}));
        let mut told = Vec::new();
        loop {
            let line = self.line();
            if line["t"] == "core" && line["id"] == id {
                return (answer_of(&line), told);
            }
            assert!(line["t"] == "changed", "{line}");
            told.push(line);
        }
    }

    fn send(&mut self, message: &Value) {
        writeln!(self.input, "{message}").unwrap();
        self.input.flush().unwrap();
    }

    /// The next line: none in `LINE_WAIT`, the daemon gone (what `attach` says to closed) or a
    /// line not JSON fails the test.
    fn line(&mut self) -> Value {
        let text = self.raw_line();
        serde_json::from_str(&text).unwrap_or_else(|e| panic!("JSON でない行: {text:?}（{e}）"))
    }

    /// The next line as it was written.
    fn raw_line(&mut self) -> String {
        match self.lines.recv_timeout(LINE_WAIT) {
            Ok(text) => text,
            Err(RecvTimeoutError::Timeout) => panic!("{LINE_WAIT:?} 待っても 1 行も来ない"),
            Err(RecvTimeoutError::Disconnected) => {
                panic!("attach の出力が閉じた（daemon が落ちた）")
            }
        }
    }

    /// A request of the core's, its answer (what changed told meanwhile set aside).
    fn core(&mut self, request: Value) -> Value {
        let id = self.next;
        self.next += 1;
        self.send(&json!({"t": "core", "id": id, "request": request}));
        loop {
            let line = self.line();
            if line["t"] == "core" && line["id"] == id {
                return answer_of(&line);
            }
            assert!(line["t"] == "changed", "{line}");
        }
    }
}

impl Drop for App {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

/// The JSON a line carries as its text.
fn text_of(said: &Value) -> Value {
    serde_json::from_str(said.as_str().expect("JSON の文字")).unwrap()
}

/// The core's answer a `core` line carries: put in as the core wrote it, not as text.
fn answer_of(line: &Value) -> Value {
    let answer = &line["answer"];
    assert!(
        answer.is_object(),
        "answer が JSON のオブジェクトでない: {line}"
    );
    answer.clone()
}

fn projects(app: &mut App) -> Vec<String> {
    app.core(json!({"op": "projects"}))["result"]["projects"]
        .as_array()
        .unwrap()
        .iter()
        .map(|p| p["name"].as_str().unwrap().to_string())
        .collect()
}

#[test]
fn an_app_reaches_the_agents_own_which_stays_when_it_goes() {
    let home = home();
    let agent = Path::new(AGENT);
    assert_eq!(run(agent, &home, "status").0, 3, "まだ動いていない");

    // The first app: the daemon started, the core's requests answered.
    let (mut first, ready) = App::attach(agent, &home, "MacBook");
    assert_eq!(ready["t"], "ready", "{ready}");
    let pid = ready["pid"].clone();
    assert!(projects(&mut first).is_empty());
    // A second app: what the first changes is told to it.
    let (mut second, again) = App::attach(agent, &home, "iMac");
    assert_eq!(again["pid"], pid, "同じ本体に繋ぐ");
    // What the first changes is its own: it reads again itself.
    let (made, own) = first
        .core_told(json!({"op": "tool", "name": "project_create", "arguments": {"project": "机"}}));
    assert!(made.get("error").is_none(), "{made}");
    assert!(
        !own.is_empty() && own.iter().all(|l| l["own"] == true),
        "{own:?}"
    );
    let told = second.line();
    assert_eq!(told["t"], "changed", "{told}");
    assert_eq!(told["own"], false, "{told}");
    assert_eq!(text_of(&told["notice"])["op"], "changed", "{told}");
    assert_eq!(projects(&mut second), ["机"]);
    // Each request with the Mac it came from: what one window holds is that Mac's.
    let project = second.core(json!({"op": "projects"}))["result"]["projects"][0]["id"].clone();
    let begun = first.core(json!({"op": "group_begin", "project": project}));
    assert!(begun.get("error").is_none(), "{begun}");
    let holds = second.core(json!({"op": "holds", "project": project}));
    assert_eq!(holds["result"]["holds"][0]["client"], "MacBook", "{holds}");
    first.core(json!({"op": "group_end", "project": project}));

    // The apps gone (their SSH sessions with them): the daemon stays, with what it holds.
    drop(first);
    drop(second);
    let (code, said) = run(agent, &home, "status");
    assert_eq!(code, 0, "{said}");
    assert!(said.contains(&pid.to_string()), "{said}");
    let (mut back, ready) = App::attach(agent, &home, "MacBook");
    assert_eq!(ready["pid"], pid);
    assert_eq!(projects(&mut back), ["机"]);
    drop(back);

    // One a home: a second daemon does nothing.
    let (code, _) = run(agent, &home, "serve");
    assert_eq!(code, 0);
    assert!(run(agent, &home, "status").1.contains(&pid.to_string()));

    // Another build (another file, as the app puts each build in a folder of its own): the daemon
    // stopped and started again from it, what it holds kept.
    let other = home.join("v2").join("specboard-agent");
    std::fs::create_dir_all(other.parent().unwrap()).unwrap();
    std::fs::copy(agent, &other).unwrap();
    let (mut newer, ready) = App::attach(&other, &home, "MacBook");
    assert_ne!(ready["pid"], pid, "{ready}");
    assert_eq!(ready["exe"], other.to_string_lossy().as_ref());
    assert_eq!(projects(&mut newer), ["机"]);
    drop(newer);

    // An app of a newer build: the daemon started again from it. One of an older build is told so,
    // and the newer one runs on, what it holds kept.
    let (mut newest, ready) = App::attach_built(agent, &home, "MacBook", "202610090900");
    assert_eq!(ready["build"], "202610090900", "{ready}");
    let newest_pid = ready["pid"].clone();
    assert_eq!(projects(&mut newest), ["机"]);
    let (_older, said) = App::attach_built(&other, &home, "iMac", "202610081200");
    assert_eq!(said["t"], "failed", "{said}");
    assert!(
        said["message"].as_str().unwrap().contains("202610090900"),
        "{said}"
    );
    assert_eq!(projects(&mut newest), ["机"]);
    assert!(
        run(agent, &home, "status")
            .1
            .contains(&newest_pid.to_string())
    );
    drop(newest);

    // Stopped from a shell, and started again.
    assert_eq!(run(&other, &home, "stop").0, 0);
    assert_eq!(run(&other, &home, "status").0, 3);
    let (code, said) = run(agent, &home, "start");
    assert_eq!(code, 0, "{said}");
    assert!(said.contains("動いています"), "{said}");
    assert_eq!(run(agent, &home, "stop").0, 0);
}

/// A daemon that has let go of its socket as it stops, but not yet of its lock (it is still on its
/// way out — as the one of another build is when an app of this one comes): the one `attach` starts
/// waits for it to be gone, rather than saying it could not start.
#[test]
fn a_daemon_on_its_way_out_is_waited_for_before_the_next_starts() {
    let home = home();
    let agent = Path::new(AGENT);
    // The lock held as the daemon going holds it, its socket gone already: let go a moment later.
    let held = std::fs::OpenOptions::new()
        .create(true)
        .truncate(false)
        .write(true)
        .open(home.join("agent.lock"))
        .unwrap();
    held.lock().unwrap();
    let going = std::thread::spawn(move || {
        std::thread::sleep(Duration::from_secs(1));
        drop(held);
    });
    let (mut app, ready) = App::attach(agent, &home, "MacBook");
    going.join().unwrap();
    assert_eq!(ready["t"], "ready", "{ready}");
    assert!(projects(&mut app).is_empty());
    drop(app);
    assert_eq!(run(agent, &home, "stop").0, 0);
}

/// The window an app names on its request goes inside the core's notice, to every app the daemon
/// holds: the app tells its windows apart by it, and the daemon passes it on as it is.
#[test]
fn the_writing_window_goes_with_what_changed() {
    let home = home();
    let agent = Path::new(AGENT);
    let (mut mine, _) = App::attach(agent, &home, "MacBook");
    let (mut theirs, _) = App::attach(agent, &home, "iMac");
    let (made, own) = mine
        .core_told(json!({"op": "tool", "name": "project_create", "arguments": {"project": "机"}}));
    assert!(made.get("error").is_none(), "{made}");
    for _ in &own {
        assert_eq!(theirs.line()["t"], "changed");
    }
    // The other app's lines, as many as the writer was told of.
    let mut told_there = |count: usize| -> Vec<Value> {
        (0..count)
            .map(|_| {
                let line = theirs.line();
                assert_eq!(line["t"], "changed", "{line}");
                line
            })
            .collect()
    };
    let write = |name: &str, window: Option<u64>| {
        let mut request = json!({"op": "tool", "name": "card_create", "arguments": {
            "project": "机", "target": format!("Schemas:{name}"), "value": {"kind": "entity"},
        }});
        if let Some(window) = window {
            request["window"] = window.into();
        }
        request
    };

    let (answer, own) = mine.core_told(write("Order", Some(2)));
    assert!(answer.get("error").is_none(), "{answer}");
    assert!(!own.is_empty());
    for line in &own {
        assert_eq!(line["own"], true, "{line}");
        assert_eq!(text_of(&line["notice"])["window"], 2, "{line}");
    }
    let there = told_there(own.len());
    for (line, mine) in there.iter().zip(&own) {
        assert_eq!(line["own"], false, "{line}");
        assert_eq!(line["notice"], mine["notice"], "{line}");
    }

    let (answer, own) = mine.core_told(write("Customer", None));
    assert!(answer.get("error").is_none(), "{answer}");
    assert!(!own.is_empty());
    for line in own.iter().chain(&told_there(own.len())) {
        assert!(text_of(&line["notice"]).get("window").is_none(), "{line}");
    }
    drop(mine);
    drop(theirs);
    assert_eq!(run(agent, &home, "stop").0, 0);
}

/// The core's answer is put in the line as the core wrote it — not written out again as text — and
/// a request sent as JSON is answered as one sent as text: what the app parses once.
#[test]
fn a_core_answer_is_put_in_the_line_as_it_is() {
    let home = home();
    let (mut app, ready) = App::attach(Path::new(AGENT), &home, "MacBook");
    assert_eq!(ready["t"], "ready", "{ready}");
    let made =
        app.core(json!({"op": "tool", "name": "project_create", "arguments": {"project": "店"}}));
    assert!(made.get("error").is_none(), "{made}");
    let request = json!({"op": "tool", "name": "project_read", "arguments": {"project": "店"}});

    let mut answers = Vec::new();
    for sent in [Value::String(request.to_string()), request.clone()] {
        let id = app.next;
        app.next += 1;
        app.send(&json!({"t": "core", "id": id, "request": sent}));
        let raw = loop {
            let raw = app.raw_line();
            if raw.starts_with(r#"{"t":"core""#) {
                break raw;
            }
        };
        let head = format!(r#"{{"t":"core","id":{id},"answer":"#);
        assert!(raw.starts_with(&head), "{raw}");
        let answer: Value = serde_json::from_str(&raw[head.len()..raw.len() - 1])
            .unwrap_or_else(|e| panic!("answer が最後のキーでない: {raw}（{e}）"));
        assert!(answer.is_object(), "{raw}");
        answers.push(answer);
    }
    assert_eq!(answers[0], answers[1]);
    assert!(answers[0].to_string().contains("店"), "{}", answers[0]);

    // What the core says to the same request asked of it directly, read beside the daemon.
    let core = specboard_core::Core::open(home.join("data").join("specboard-core.db")).unwrap();
    let direct: Value = serde_json::from_str(&core.call(&request.to_string())).unwrap();
    assert_eq!(answers[0], direct);
}

/// The window's readings of a tree are answered apart from the app's other requests, in the order
/// asked: a request sent behind them is not held until they are done. Readings of a project of
/// some size and a ping are sent together; the order the answers come in is held, not the time.
#[test]
fn the_windows_readings_of_a_tree_do_not_hold_the_apps_next_request() {
    let home = home();
    let (mut app, ready) = App::attach(Path::new(AGENT), &home, "MacBook");
    assert_eq!(ready["t"], "ready", "{ready}");
    let file = std::fs::read_to_string(
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../tests/fixtures/projects/large.json"),
    )
    .unwrap();
    let read = app.core(json!({"op": "project_file_read", "text": file}));
    assert!(read.get("error").is_none(), "{read}");
    let project = app.core(json!({"op": "projects"}))["result"]["projects"][0]["id"].clone();

    let first = app.next;
    let readings = 4;
    for n in 0..readings {
        app.send(&json!({"t": "core", "id": first + n,
            "request": {"op": "project_detail", "project": project}}));
    }
    let ping = first + readings;
    app.send(&json!({"t": "core", "id": ping, "request": {"op": "ping"}}));
    app.next = ping + 1;
    let mut answered = Vec::new();
    while answered.len() < readings as usize + 1 {
        let line = app.line();
        if line["t"] == "core" {
            assert!(answer_of(&line).get("error").is_none(), "{line}");
            answered.push(line["id"].as_u64().unwrap());
        }
    }
    let at = |id: u64| answered.iter().position(|a| *a == id).unwrap();
    assert!(
        at(ping) < at(first + readings - 1),
        "読みが済むまで次の頼みが待った: {answered:?}"
    );
    let reads: Vec<u64> = answered.iter().copied().filter(|a| *a != ping).collect();
    assert_eq!(
        reads,
        (first..first + readings).collect::<Vec<_>>(),
        "読みの答えは頼んだ順"
    );
    // What is asked next is answered as before, and what the readings were sent is remembered:
    // asked with the digest held, only what changed comes back.
    let whole = app.core(json!({"op": "project_detail", "project": project}));
    let digest = whole["result"]["digest"].as_str().unwrap().to_string();
    let since = app.core(json!({"op": "project_detail", "project": project, "since": digest}));
    assert_eq!(since["result"]["delta"], true, "{since}");
}

#[test]
fn a_database_a_newer_core_moved_on_is_not_opened_and_the_app_is_told_why() {
    let home = home();
    let agent = Path::new(AGENT);
    let data = home.join("data");
    std::fs::create_dir_all(&data).unwrap();
    let place = data.join("specboard-core.db");
    specboard_core::Core::create(&place).unwrap().close();
    let newer = "core_9999_from_a_newer_core";
    rusqlite::Connection::open(&place)
        .unwrap()
        .execute("INSERT INTO _migrations (name) VALUES (?1)", [newer])
        .unwrap();

    // Not opened: the app is told why where it is told the agent cannot be reached, and no daemon
    // runs on it.
    let (_app, said) = App::attach(agent, &home, "MacBook");
    assert_eq!(said["t"], "failed", "{said}");
    let message = said["message"].as_str().unwrap();
    assert!(
        message.contains(
            "新しいバージョンの SpecBoard で更新されていて、このバージョンでは開けません"
        ),
        "{message}"
    );
    assert!(message.contains(&place.display().to_string()), "{message}");
    assert_eq!(run(agent, &home, "status").0, 3);
    let (code, _) = run(agent, &home, "start");
    assert_eq!(code, 1);
    // Nothing was written to it.
    let marks: Vec<String> = rusqlite::Connection::open(&place)
        .unwrap()
        .prepare("SELECT name FROM _migrations")
        .unwrap()
        .query_map([], |r| r.get(0))
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    assert!(marks.contains(&newer.to_string()), "{marks:?}");
}

#[test]
fn an_app_reads_why_the_agent_cannot_start_in_its_screens_language_on_a_host_with_none_set() {
    let home = home();
    let agent = Path::new(AGENT);
    let place = home.join("data").join("specboard-core.db");
    std::fs::create_dir_all(place.parent().unwrap()).unwrap();
    specboard_core::Core::create(&place).unwrap().close();
    rusqlite::Connection::open(&place)
        .unwrap()
        .execute(
            "INSERT INTO _migrations (name) VALUES (?1)",
            ["core_9999_from_a_newer_core"],
        )
        .unwrap();
    // A host whose session says no language, an app whose screen is in English.
    let mut child = Command::new(agent)
        .args(["attach", "--lang", "en"])
        .env("SPECBOARD_AGENT_HOME", &*home)
        .env_remove("LC_ALL")
        .env_remove("LC_MESSAGES")
        .env_remove("LANG")
        .env_remove("SPECBOARD_AGENT_BUILD")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .unwrap();
    let mut input = child.stdin.take().unwrap();
    writeln!(
        input,
        "{}",
        json!({"t": "hello", "client": "MacBook", "lang": "en"})
    )
    .unwrap();
    drop(input);
    let mut line = String::new();
    BufReader::new(child.stdout.take().unwrap())
        .read_line(&mut line)
        .unwrap();
    let _ = child.wait();
    let said: Value = serde_json::from_str(&line).unwrap_or_else(|e| panic!("{line:?}: {e}"));
    assert_eq!(said["t"], "failed", "{said}");
    let message = said["message"].as_str().unwrap();
    assert!(message.contains("newer SpecBoard"), "{message}");
    assert!(
        !message
            .chars()
            .any(|c| matches!(c, '\u{3040}'..='\u{30ff}' | '\u{4e00}'..='\u{9fff}')),
        "{message}"
    );
}

#[test]
fn an_answer_the_app_does_not_take_whole_lets_the_app_go() {
    use std::io::Read;
    use std::os::unix::net::UnixStream;
    let home = home();
    let (mut app, ready) = App::attach(Path::new(AGENT), &home, "MacBook");
    assert_eq!(ready["t"], "ready", "{ready}");
    let file = std::fs::read_to_string(
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../tests/fixtures/projects/large.json"),
    )
    .unwrap();
    let read = app.core(json!({"op": "project_file_read", "text": file}));
    assert!(read.get("error").is_none(), "{read}");
    let project = app.core(json!({"op": "projects"}))["result"]["projects"][0]["id"].clone();

    // An app straight on the socket, which asks for the whole project and then reads nothing.
    let mut stuck = UnixStream::connect(home.join("agent.sock")).unwrap();
    writeln!(stuck, "{}", json!({"t": "hello", "client": "Stuck"})).unwrap();
    let mut said = Vec::new();
    let mut byte = [0u8; 1];
    while said.last() != Some(&b'\n') {
        stuck.read_exact(&mut byte).unwrap();
        said.push(byte[0]);
    }
    writeln!(
        stuck,
        "{}",
        json!({"t": "core", "id": 1, "request": {"op": "project_detail", "project": project}})
    )
    .unwrap();
    std::thread::sleep(Duration::from_secs(3));

    // Another app's write is answered without waiting on the one that does not read.
    let started = std::time::Instant::now();
    let (made, _) = app.core_told(
        json!({"op": "tool", "name": "project_update", "arguments": {
        "project": project, "value": {"description": "あとから"}}}),
    );
    let took = started.elapsed();
    assert!(made.get("error").is_none(), "{made}");
    assert!(
        took < Duration::from_secs(1),
        "ほかのアプリの書き込みが {took:?} 待った"
    );

    // Still not reading, for as long as its answer can take to be made on a slow machine and then
    // wait on it for the daemon's 2 seconds: the daemon gives it up meanwhile.
    std::thread::sleep(Duration::from_secs(5));
    // What it is sent after the answer it could not take whole does not run on from the cut line:
    // the connection is closed instead.
    let _ = writeln!(
        stuck,
        "{}",
        json!({"t": "core", "id": 2, "request": {"op": "ping"}})
    );
    // macOS refuses the option on a connection the other end closed already; reading ends at once then.
    let _ = stuck.set_read_timeout(Some(Duration::from_secs(5)));
    let mut rest = Vec::new();
    let closed = loop {
        let mut chunk = [0u8; 65536];
        match stuck.read(&mut chunk) {
            Ok(0) => break true,
            Ok(n) => rest.extend_from_slice(&chunk[..n]),
            Err(_) => break false,
        }
    };
    let rest = String::from_utf8_lossy(&rest);
    assert!(
        closed,
        "接続が閉じられていない（{} バイト読んだ）",
        rest.len()
    );
    assert!(
        !rest.contains(r#""id":2"#),
        "途中の行のあとに次の行がつながった"
    );
}
