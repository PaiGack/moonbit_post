///|
async fn tmp_read_raw_for(pty : @pty.Pty, timeout_ms : Int32) -> String {
  let buf = StringBuilder()
  for ;; {
    let next = @async.with_timeout_opt(timeout_ms, () => pty.read_some()) catch {
      _ => break
    }
    match next {
      Some(Some(bytes)) => buf.write_string(@utf8.decode_lossy(bytes))
      _ => break
    }
  }
  buf.to_string()
}

///|
async test "tmp verify importer lists candidates in fresh build" {
  let cwd = @env.current_dir().unwrap_or(".")
  let app = "\{cwd}/_build/verify4/native/debug/build/cmd/mpost/mpost.exe"
  let root = @fs.tmpdir(prefix="mpostverify")
  defer @async.protect_from_cancel(() => ws_cleanup(root))
  plant_native_request(root, "uptop")
  @fs.write_file(
    "\{root}/api.json",
    "{\"info\":{\"name\":\"verify\"},\"item\":[]}",
  )
  @async.with_timeout(20000, () => {
    @pty.with_pty(
      app,
      [],
      rows=40,
      cols=120,
      cwd=root,
      extra_env={ "MPOST_WORKSPACE": "" },
      pty => {
        let first = ws_read_until(pty, "uptop")
        if !first.contains("uptop") {
          fail("planted request not drawn: \{first}")
        }
        ignore(ws_drain(pty))
        ws_send(pty, "o")
        let picker = ws_read_plain(pty, "path: ")
        if !picker.contains("path: ") {
          fail("o did not open the importer: \{picker}")
        }
        let raw = tmp_read_raw_for(pty, 1000)
        @fs.write_file("\{cwd}/tmp_pty_raw.txt", raw)
        let listed = strip_ansi(raw)
        if !listed.contains("api.json") {
          fail("candidate files were not listed: \{listed}")
        }
        if !listed.contains("../") {
          fail("parent entry not listed: \{listed}")
        }
        ws_send(pty, "\u{1b}")
        ignore(ws_drain(pty))
        ws_send(pty, "q")
        ignore(ws_drain(pty))
      },
    )
  })
}
