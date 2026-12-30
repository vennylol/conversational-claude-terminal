; Conversational Claude Terminal: hands-free conversation with Claude Code, using OpenWhispr.
; Press the shortcut (Win+H by default) in any window, talk, and stop. Your message goes to the Claude Code tab
; open in Herdr over SSH (see server/say.py), so no window is switched and no keys are pressed on this PC.
; Say "stop listening" to end by voice. This script only reads the microphone's volume level; OpenWhispr does
; the recording and the writing up. Settings are in config.ini. Run it with --check to test your setup.
#Requires AutoHotkey v2.0
#SingleInstance Force
#UseHook

CONFIG := A_ScriptDir "\config.ini"
Setting(section, key, default := "") {
    value := Trim(IniRead(CONFIG, section, key, ""))
    return value = "" ? default : value
}
global HOST          := Setting("server", "Host")
global SAY_PATH      := Setting("server", "SayPath", "conversational-claude-terminal/server/say.py")
global TOGGLE_KEY    := Setting("voice", "Hotkey", "#h")
global MIC           := Setting("voice", "Mic")
global QUIET_MS      := Integer(Setting("voice", "QuietMs", 2000))
global MIN_LEVEL     := Float(Setting("voice", "MinLevel", 0.04))
global IDLE_OFF_MS   := Integer(Setting("voice", "IdleOffMs", 30000))
global VOICE_RATIO   := 1.8      ; how much louder than the room counts as talking (lower = more sensitive)
global MIN_SPEECH_MS := 400, PASTE_WAIT_MS := 45000
global phase := "off", misses := 0, idleAt := 0, checkAt := 0, lastId := 0, holdUntil := 0, term := 0, meters := [], live := 0, lastMic := 0
global t0 := 0, lastLoud := 0, speechMs := 0, loudRun := 0, levels := [], floorLvl := 0, sendAt := 0, shown := "", hi := 0.0, loudN := 0, n := 0, stuck := 0, lastP := -1

; By default AutoHotkey taps Ctrl to hide the Start menu when Win is let go. With Win held that is
; Ctrl+Win, OpenWhispr's own shortcut, so use a key that does nothing instead.
A_MenuMaskKey := "vkE8"
SendMode "Event"
SetKeyDelay -1, -1

if (HOST = "") {
    MsgBox "Copy config.example.ini to config.ini and set Host first.", "Conversational Claude Terminal"
    ExitApp
}
if (A_Args.Length && A_Args[1] = "--check") {
    Check()
    ExitApp
}
Hotkey TOGGLE_KEY, Toggle
Hotkey "F24", Toggle      ; for a PowerToys remap, see the README
A_IconTip := "Conversational Claude Terminal: off (" KeyLabel() " to talk)"
Note("Ready. Press " KeyLabel() " to talk.", 5000)
TrimLog()
Log("started")
SetTimer Poll, 50
OnExit StopRecording

KeyLabel() {              ; "#h" -> "Win+H"
    k := RegExReplace(TOGGLE_KEY, "[#^!+<>*~$]")
    return (InStr(TOGGLE_KEY, "^") ? "Ctrl+" : "") (InStr(TOGGLE_KEY, "!") ? "Alt+" : "") (InStr(TOGGLE_KEY, "+") ? "Shift+" : "") (InStr(TOGGLE_KEY, "#") ? "Win+" : "") StrUpper(k)
}

Toggle(key) {
    Log("shortcut pressed: " key)
    KeyWait RegExReplace(key, "[#^!+<>*~$]")
    WaitForModifiers()
    if (phase = "off")
        TurnOn()
    else
        TurnOff("Off")
}

WaitForModifiers() {
    for k in ["Ctrl", "Alt", "Shift", "LWin", "RWin"]
        KeyWait k
}

#HotIf phase = "sending" or A_TickCount < holdUntil
; Messages are read from OpenWhispr's history, so its paste isn't needed. If "Paste at cursor" is on, swallow it.
^+v::
^v:: {
    if GetKeyState("v", "P")
        Send "{Blind}v"       ; V is really held down, so this is your own paste
}
#HotIf

TurnOn() {
    global term, misses, lastId
    term := WinExist("ahk_exe WindowsTerminal.exe")   ; only decides which screen the bar shows on
    row := Newest()
    if IsObject(row)
        lastId := Max(lastId, row.id)      ; never resend an old message
    else {
        Note("OpenWhispr isn't answering. Is it open?", 6000)
        Log("no answer from OpenWhispr")
        return
    }
    if !OpenMeters() {
        Note("Can't find a microphone", 6000)
        Log("no mic found")
        return
    }
    TrimLog()
    Log("on")
    misses := 0
    Listen()
}

StopRecording(*) {        ; never leave OpenWhispr recording when the script closes
    if (phase = "listening" or phase = "starting")
        Api("POST", "dictation/cancel")
}

TurnOff(msg) {
    global phase
    was := phase
    phase := "off"
    WaitForModifiers()
    if (was = "listening" or was = "starting")
        Api("POST", "dictation/cancel")    ; throw the recording away, so nothing is typed anywhere
    CloseMeters()
    A_IconTip := "Conversational Claude Terminal: off (" KeyLabel() " to talk)"
    Note(msg, StrLen(msg) > 30 ? 6000 : 2500)
    Log("off: " msg)
}

Listen() {
    global
    speechMs := 0, loudRun := 0, shown := "", hi := 0.0, loudN := 0, n := 0
    t0 := A_TickCount, lastLoud := t0, live := 0, stuck := 0, lastP := -1
    for m in meters
        m.prev := -1, m.moves := 0
    phase := "starting"
    if !StartRecording() {
        if (phase = "starting")
            TurnOff("OpenWhispr isn't recording. " KeyLabel() " to try again.")
        return
    }
    t0 := A_TickCount, lastLoud := t0, checkAt := t0 + 1000, idleAt := 0
    phase := "listening"
    A_IconTip := "Conversational Claude Terminal: listening"
    Note("Listening",, "3DD68C")
    shown := "Listening"
}

State() {                 ; what OpenWhispr is doing: idle, recording, processing..., or "" if it didn't answer
    return RegExMatch(Api("GET", "dictation/status"), '"state"\s*:\s*"(\w+)"', &m) ? m[1] : ""
}

StartRecording() {        ; it ignores the command while busy, so wait for idle first, then check it really started
    began := A_TickCount, cancelled := false
    while ((st := State()) != "idle") {
        if (phase != "starting" or A_TickCount - began > 10000)
            return false
        if (A_TickCount - began > 5000 and !cancelled)
            cancelled := true, Log("stuck in " st ", cancelling"), Api("POST", "dictation/cancel")
        Sleep 50
    }
    if (phase != "starting")
        return false
    TapDictation()
    began := A_TickCount
    while (State() != "recording") {
        if (phase != "starting" or A_TickCount - began > 3000) {
            Api("POST", "dictation/cancel")
            return false
        }
        Sleep 50
    }
    if (phase != "starting") {     ; switched off in the meantime
        Api("POST", "dictation/cancel")
        return false
    }
    return true
}

TapDictation() {          ; start or stop OpenWhispr through its local API, so no keys are pressed
    if (Api("POST", "dictation/toggle") = "")
        Log("no answer to toggle")
    if (phase != "off")
        loop 15 {
            HidePanel()
            Sleep 10
        }
}

Api(method, path) {       ; OpenWhispr's local API; returns the reply, or "" if it failed
    try {
        cfg := FileRead(EnvGet("USERPROFILE") "\.openwhispr\cli-bridge.json", "UTF-8")
        if !(RegExMatch(cfg, '"port"\s*:\s*(\d+)', &port) and RegExMatch(cfg, '"token"\s*:\s*"([^"]+)"', &token))
            return ""
        req := ComObject("WinHttp.WinHttpRequest.5.1")
        req.SetTimeouts(500, 500, 1000, 4000)
        req.Open(method, "http://127.0.0.1:" port[1] "/v1/" path, true)
        req.SetRequestHeader("Authorization", "Bearer " token[1])
        req.SetRequestHeader("Content-Type", "application/json")
        req.Send(method = "POST" ? "{}" : "")
        loop 400 {
            if req.WaitForResponse(0) {
                if (req.Status != 200)
                    return ""
                st := ComObject("ADODB.Stream")      ; decode as UTF-8 ourselves
                st.Type := 1, st.Open(), st.Write(req.ResponseBody)
                st.Position := 0, st.Type := 2, st.Charset := "utf-8"
                return st.ReadText()
            }
            if (phase != "off")
                HidePanel()
            Sleep 10
        }
    }
    return ""
}

Newest() {                ; the latest finished dictation {id, text}, or 0 if OpenWhispr didn't answer
    j := Api("GET", "transcriptions/list?limit=1")
    if (j = "")
        return 0
    if !RegExMatch(j, '"id"\s*:\s*(\d+)', &id)
        return {id: 0, text: ""}
    if !(RegExMatch(j, '"status"\s*:\s*"completed"') and RegExMatch(j, '"text"\s*:\s*"((?:[^"\\]|\\.)*+)"', &t))
        return {id: 0, text: ""}
    return {id: Integer(id[1]), text: Unescape(t[1])}
}

Unescape(s) {             ; JSON string escapes
    static esc := Map("n", "`n", "r", "`r", "t", "`t", "b", "", "f", "")
    out := "", at := 1
    while p := InStr(s, "\",, at) {
        out .= SubStr(s, at, p - at), c := SubStr(s, p + 1, 1)
        if (c = "u")
            out .= Chr(Integer("0x" SubStr(s, p + 2, 4))), at := p + 6
        else
            out .= esc.Has(c) ? esc[c] : c, at := p + 2
    }
    return out SubStr(s, at)
}

; OpenWhispr's own panel in the corner. Hidden during a conversation, as the bar shows the same thing.
; It still appears for normal OpenWhispr dictation.
HidePanel() {
    if hwnd := WinExist("Voice Recorder ahk_exe OpenWhispr.exe")
        try WinHide hwnd
}

Poll() {
    global
    if (phase != "off")
        HidePanel()
    if (phase = "sending") {
        row := Newest()
        if (phase != "sending")
            return
        if (IsObject(row) and row.id > lastId) {
            lastId := row.id, phase := "pasted", holdUntil := A_TickCount + 1500
            SetTimer OnText.Bind(row.text), -1
            return
        }
        st := State()
        if (phase != "sending")
            return
        idleAt := (st != "idle") ? 0 : idleAt ? idleAt : A_TickCount
        if (idleAt and A_TickCount - idleAt > 1000) {          ; finished with nothing to say: a noise, not words
            Log("nothing in it"), Listen()
        } else if (A_TickCount - sendAt > PASTE_WAIT_MS) {
            Log("no text arrived, state " st), Listen()
        }
        return
    }
    if (phase != "listening")
        return
    if (A_TickCount > checkAt) {        ; the mic meter can't tell: other apps, such as screen recorders, keep the mic live too
        st := State()
        if (phase != "listening")
            return
        checkAt := A_TickCount + 1000
        if (st = "idle") {
            misses += 1
            Log("OpenWhispr wasn't recording (" misses ")")
            if (misses >= 3)
                TurnOff("OpenWhispr keeps stopping. " KeyLabel() " to try again.")
            else
                Listen()
            return
        }
    }
    now := A_TickCount, p := ReadMics()
    if !live {                 ; no mic is moving yet, so nothing is recording
        lastLoud := now
        if (now - t0 > 6000)
            TurnOff("No mic is recording. Check the microphone in OpenWhispr.")
        return
    }
    stuck := (p = lastP) ? stuck + 1 : 0, lastP := p
    if (p > 0 and stuck >= 40) {      ; same number for 2 seconds: OpenWhispr has stopped recording
        phase := "stopped"
        Log("mic level froze at " Round(p, 4))
        TurnOff("OpenWhispr stopped recording")
        return
    }
    levels.Push(p)
    if (levels.Length > 400)
        levels.RemoveAt(1)
    n += 1, hi := Max(hi, p)
    if (n = 1 or Mod(n, 10) = 0)
        floorLvl := Quietest()
    limit := Min(0.12, Max(MIN_LEVEL, floorLvl * VOICE_RATIO))
    if (p > limit) {
        loudN += 1
        loudRun += 1, speechMs += 50
        if (loudRun >= 2)
            lastLoud := now
    } else
        loudRun := 0
    quiet := now - lastLoud
    if (Mod(n, 40) = 0) {
        Log("listening: max=" Round(hi, 3) " room=" Round(floorLvl, 3) " limit=" Round(limit, 3) " loud=" loudN "/40 speech=" speechMs " quiet=" quiet)
        hi := 0.0, loudN := 0
    }
    if (speechMs < MIN_SPEECH_MS)
        say := "Listening", colour := "3DD68C"
    else if (quiet < 700)
        say := "Hearing you", colour := "4C9DFF"
    else
        say := "Sending in " Ceil((QUIET_MS - quiet) / 1000), colour := "FFB224"
    if (say != shown and quiet < QUIET_MS or say = "Listening" and shown != say)
        shown := say, Note(say,, colour)
    if (speechMs < MIN_SPEECH_MS) {
        if (quiet > 2000)
            speechMs := 0          ; a click or a cough, not talking
        if (now - t0 > IDLE_OFF_MS and quiet > 2000)   ; not if you have just started talking
            TurnOff("Off after " Round(IDLE_OFF_MS / 1000) " seconds of quiet. " KeyLabel() " to start again.")
    } else if (quiet >= QUIET_MS) {
        Log("quiet: speech=" speechMs "ms floor=" Round(floorLvl, 4))
        row := Newest()
        if (phase != "listening")
            return
        if IsObject(row)
            lastId := Max(lastId, row.id)
        phase := "sending", sendAt := now, idleAt := 0, misses := 0
        Note("Writing it up",, "B48CFF")
        TapDictation()
    }
}

OnText(text) {            ; check a finished message, then send it
    global phase
    if (phase != "pasted")
        return
    ; "stop listening" anywhere: take it out, send whatever is left, then turn off
    last := RegExMatch(text, "i)\bstop[\s-]+listening\b") > 0
    if last {
        text := Trim(RegExReplace(text, "i)[\s,;]*(?:\b(?:please|ok|okay|then|and|now|so)\b[\s,]*)*\bstop[\s-]+listening\b[.!?,;]*"), " ,;`r`n")
        if !RegExMatch(text, "\w") {
            TurnOff("Off")
            return
        }
    }
    if RegExMatch(RegExReplace(StrLower(text), "[^a-z]"), "^(m+h*m*|m+h+u*m+|h+m+|h+u+h+|u+[hm]+|u+h+h*u+[hm]+|a+h+|o+h+|e+r+m*|e+h+|coughs?|coughing|sneezes?|sighs?|throatclearing|clearsthroat)+$") {
        Log("ignored a noise")
        if last {
            TurnOff("Off")
            return
        }
        Sleep 300
        if (phase = "pasted")
            Listen()
        return
    }
    phase := "delivering"
    Note("Sending",, "B48CFF")
    res := Deliver(text)
    if (phase != "delivering")
        return
    if (res != "OK") {
        Log("not sent: " res)
        Sleep 1200            ; OpenWhispr puts the old clipboard back first
        A_Clipboard := text
        TurnOff(res = "BLOCKED" ? "Claude is waiting for your answer. Message copied."
            : res = "NOCLAUDE" ? "No Claude tab open in Herdr. Message copied."
            : "Couldn't reach the server. Message copied.")
        return
    }
    Log("sent after " (A_TickCount - sendAt) "ms")
    if last
        TurnOff("Sent, and off")
    else
        Listen()
}

Deliver(text, args := "") {           ; hand the message to say.py on the server; returns its one-line answer
    inF := A_Temp "\claude-voice-in.txt", outF := A_Temp "\claude-voice-out.txt"
    res := ""
    try {
        f := FileOpen(inF, "w", "UTF-8-RAW"), f.Write(text), f.Close()
        RunWait A_ComSpec ' /c "ssh -T -o BatchMode=yes -o ConnectTimeout=4 -o ServerAliveInterval=4 -o ServerAliveCountMax=2 ' HOST ' ' SAY_PATH args ' < "' inF '" > "' outF '" 2>&1"',, "Hide"
        res := Trim(FileRead(outF, "UTF-8"), " `r`n")
    }
    for f in [inF, outF]
        try FileDelete f
    return res
}

OpenMeters() {            ; every active microphone, the Windows default first (or only those matching Mic in config.ini)
    global meters
    CloseMeters()
    devices := ComObject("{BCDE0395-E52F-467C-8E3D-C4579291692E}", "{A95664D2-9614-4F35-A746-DE8DB63617E6}")
    d := 0, list := 0, count := 0, defaultId := ""
    try ComCall(4, devices, "int", 1, "int", 0, "ptr*", &d), defaultId := DeviceId(d), ObjRelease(d)
    ComCall(3, devices, "int", 1, "uint", 1, "ptr*", &list)
    ComCall(3, list, "uint*", &count)
    iid := Buffer(16)
    DllCall("ole32\CLSIDFromString", "wstr", "{C02216F6-8C67-4B5B-9D00-D008E73E0064}", "ptr", iid)   ; IAudioMeterInformation
    loop count {
        ComCall(4, list, "uint", A_Index - 1, "ptr*", &d)
        name := DeviceName(d), p := 0
        if (MIC = "" or InStr(name, MIC)) {
            try {
                ComCall(3, d, "ptr", iid, "uint", 23, "ptr", 0, "ptr*", &p)
                m := {name: name, ptr: p, prev: -1, moves: 0, now: 0.0}
                if (DeviceId(d) = defaultId)
                    meters.InsertAt(1, m)
                else
                    meters.Push(m)
            }
        }
        ObjRelease(d)
    }
    ObjRelease(list)
    return meters.Length
}

DeviceId(d) {
    p := 0
    ComCall(5, d, "ptr*", &p)
    id := StrGet(p, "UTF-16")
    DllCall("ole32\CoTaskMemFree", "ptr", p)
    return id
}

DeviceName(d) {           ; the friendly name, such as "Microphone (USB Audio)"
    store := 0, key := Buffer(20, 0), val := Buffer(24, 0), name := "unknown"
    try {
        ComCall(4, d, "uint", 0, "ptr*", &store)
        DllCall("ole32\CLSIDFromString", "wstr", "{A45C254E-DF1C-4EFD-8020-67D146A850E0}", "ptr", key)
        NumPut("uint", 14, key, 16)
        ComCall(5, store, "ptr", key, "ptr", val)
        if (NumGet(val, 0, "ushort") = 31)
            name := StrGet(NumGet(val, 8, "ptr"), "UTF-16")
        DllCall("ole32\PropVariantClear", "ptr", val)
        ObjRelease(store)
    }
    return name
}

CloseMeters() {
    global
    for m in meters
        ObjRelease(m.ptr)
    meters := [], live := 0
}

; A mic that isn't recording keeps returning the same number, so a changing number means it's in use.
ReadMics() {
    global live, lastMic, levels
    for m in meters {
        v := 0.0
        try ComCall(3, m.ptr, "float*", &v)
        if (m.prev >= 0 and v != m.prev)
            m.moves += 1
        m.prev := v, m.now := v
    }
    if !live
        for i, m in meters
            if (m.moves >= 3 and (i = 1 or A_TickCount - t0 > 1500)) {     ; give the default mic a head start over virtual ones
                live := i
                if (lastMic != i)
                    levels := [], lastMic := i
                Log("using " m.name)
                break
            }
    return live ? meters[live].now : 0.0
}

Quietest() {              ; background level: the 10th percentile of the last 20 seconds or so
    s := ""
    for v in levels
        s .= Format("{:.5f}", v) "`n"
    a := StrSplit(Sort(RTrim(s, "`n"), "N"), "`n")
    return Number(a[Max(1, Integer(a.Length * 0.1))])
}

; The status bar, bottom right of the terminal's screen. It never takes focus and clicks pass through it.
Note(msg, ms := 0, colour := "8A8F98") {
    global bar, dot, label
    if !IsSet(bar) {
        bar := Gui("-Caption +AlwaysOnTop +ToolWindow +E0x08000020", "Conversational Claude Terminal status")
        bar.BackColor := "1F1F23"
        bar.MarginX := 0, bar.MarginY := 0
        bar.SetFont("s9 c8A8F98", "Segoe UI")
        dot := bar.AddText("x14 y9 w14 h18", Chr(0x25CF))
        bar.SetFont("s10 cF2F2F2", "Segoe UI")
        label := bar.AddText("x32 y8 w300 h20", "")
        DllCall("dwmapi\DwmSetWindowAttribute", "ptr", bar.Hwnd, "int", 33, "int*", 2, "int", 4)   ; rounded corners
    }
    dot.SetFont("c" colour)
    label.Value := msg
    w := Round(Max(140, 54 + StrLen(msg) * 6.2)), scale := A_ScreenDPI / 96
    label.Move(,, w - 40)
    mon := MonitorGetPrimary()
    if (term and WinExist("ahk_id " term)) {
        WinGetPos &wx, &wy, &ww, &wh, "ahk_id " term
        loop MonitorGetCount() {
            MonitorGet A_Index, &l, &t, &rr, &b
            if (wx + ww / 2 >= l and wx + ww / 2 < rr and wy + wh / 2 >= t and wy + wh / 2 < b)
                mon := A_Index
        }
    }
    MonitorGetWorkArea mon, &l, &t, &rr, &b
    bar.Show("NA w" w " h36 x" Round(rr - (w + 16) * scale) " y" Round(b - (36 + 16) * scale))
    SetTimer ClearNote, ms ? -ms : 0
}
ClearNote() {
    if IsSet(bar)
        bar.Hide()
}

TrimLog() {               ; past 200 KB, keep only the newest 500 lines
    f := A_ScriptDir "\log.txt"
    try {
        if (FileGetSize(f) < 204800)
            return
        lines := StrSplit(RTrim(FileRead(f), "`r`n"), "`n", "`r"), out := ""
        loop Min(500, lines.Length)
            out .= lines[lines.Length - Min(500, lines.Length) + A_Index] "`n"
        w := FileOpen(f, "w"), w.Write(out), w.Close()
    }
}

Log(msg) {
    try FileAppend FormatTime(, "yyyy-MM-dd HH:mm:ss") " " msg "`n", A_ScriptDir "\log.txt"
}

Check() {                 ; tests each part and writes check.txt. Nothing is recorded or sent.
    out := "OpenWhispr: " ((st := State()) = "" ? "NOT ANSWERING (is it open?)" : "ok, " st) "`n"
    out .= "Saved history: " (IsObject(row := Newest()) ? (row.id ? "ok" : "no finished dictation yet (make one, and leave history on)") : "NOT ANSWERING") "`n"
    out .= "Microphones: " (OpenMeters() ? "" : "NONE FOUND") "`n"
    for m in meters
        out .= "  " m.name "`n"
    CloseMeters()
    res := Deliver("test", " --dry-run")
    out .= "Server: " (res = "" ? "NO ANSWER" : InStr(res, "DRYRUN") = 1 ? "ok, messages would go to " SubStr(res, 8) : res) "`n"
    f := FileOpen(A_ScriptDir "\check.txt", "w", "UTF-8"), f.Write(out), f.Close()
    Note("Check finished. See check.txt.", 0)
    Sleep 3000
}
