(() => {
  "use strict";

  // Rules: pure functions without access to the page.

  const CAPTURE_SCOPES = ["collection", "reflection"];

  function missingConditions({ granted, speechDone }) {
    const missing = CAPTURE_SCOPES.filter((scope) => !granted.has(scope));
    return speechDone ? missing : [...missing, "speech"];
  }

  function canStart(session) {
    return session.take === "none" && missingConditions(session).length === 0;
  }

  // Same rule as StudyExportProjection.requiredScopes in the app.
  function requiredShareScopes({ hasNotes, experimental }) {
    return ["collection", ...(hasNotes ? ["reflection"] : []), ...(experimental ? ["research"] : []), "secondary", "sharing"];
  }

  function shareBlockers(session) {
    return requiredShareScopes(session).filter((scope) => !session.granted.has(scope));
  }

  function clamp(value, low, high) {
    return Math.min(Math.max(value, low), high);
  }

  function percent(seconds, duration) {
    return duration > 0 ? clamp(seconds / duration, 0, 1) * 100 : 0;
  }

  function formatTime(seconds) {
    const pad = (value) => String(value).padStart(2, "0");
    const whole = Math.max(0, Math.floor(seconds));
    const hours = Math.floor(whole / 3600);
    const rest = `${pad(Math.floor((whole % 3600) / 60))}:${pad(whole % 60)}`;
    return hours ? `${hours}:${rest}` : rest;
  }

  // Seconds, null for an empty field, NaN for anything that is not a time.
  function parseTime(text) {
    const value = text.trim();
    if (!value) return null;
    const match = /^(\d{1,3}):([0-5]\d)$/.exec(value);
    return match ? Number(match[1]) * 60 + Number(match[2]) : NaN;
  }

  function noteErrors({ text, author, start, end, duration }) {
    const errors = {};
    if (!text.trim()) errors.text = "Beschreiben Sie, was im Video zu sehen ist.";
    if (!author.trim()) errors.author = "Geben Sie ein Pseudonym an.";
    for (const [field, value] of [["start", start], ["end", end]]) {
      if (Number.isNaN(value)) errors[field] = "Schreiben Sie die Zeit wie 16:20.";
      else if (value > duration) errors[field] = `Das Video endet bei ${formatTime(duration)}.`;
    }
    if (!errors.start && !errors.end && end !== null && end < start) errors.end = "Das Ende liegt vor dem Beginn.";
    return errors;
  }

  function formatRange({ start, end }, separator = "–") {
    return end > start ? `${formatTime(start)}${separator}${formatTime(end)}` : formatTime(start);
  }

  function ticks(duration, step = 600) {
    const seconds = [];
    for (let at = 0; at < duration; at += step) seconds.push(at);
    return seconds.map((at, index) => ({ at, label: index === seconds.length - 1 ? `${at / 60} min` : String(at / 60) }));
  }

  // Page.

  const data = window.VIDEOGRAPHR_DEMO_DATA;
  const { questions, duration } = data.video;
  const $ = (selector) => document.querySelector(selector);
  const views = [...document.querySelectorAll("[data-view]")];
  const tabs = [...document.querySelectorAll("[data-tab]")];
  const fields = { title: $("#f-title"), duration: $("#f-duration"), subject: $("#f-subject"), grade: $("#f-grade"), goal: $("#f-goal") };
  const noteFields = { text: $("#note-text"), start: $("#note-start"), end: $("#note-end"), author: $("#note-author") };
  // One simulated minute passes per second.
  const TICK_MS = 250;
  const TICK_SECONDS = 15;

  const state = {
    granted: new Set(data.scopes.filter((scope) => scope.granted).map((scope) => scope.id)),
    experimental: false,
    speech: "idle", // idle, speaking, spoken, listening, done
    take: "none", // none, running, done
    elapsed: 0,
    planned: 45,
    position: data.video.position,
    playing: false,
    question: "learning",
    notes: data.video.notes.map((note) => ({ ...note })),
    removed: null,
    nextNote: 1,
  };
  let toastTimer;
  let takeTimer;
  let playTimer;

  const session = () => ({
    granted: state.granted,
    speechDone: state.speech === "done",
    take: state.take,
    hasNotes: state.notes.length > 0,
    experimental: state.experimental,
  });
  const scopeById = (id) => data.scopes.find((scope) => scope.id === id);

  function make(tag, className, text) {
    const element = document.createElement(tag);
    if (className) element.className = className;
    if (text) element.textContent = text;
    return element;
  }

  function icon(name, className = "") {
    const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    svg.setAttribute("class", `icon ${className}`.trim());
    svg.setAttribute("aria-hidden", "true");
    const use = document.createElementNS("http://www.w3.org/2000/svg", "use");
    use.setAttribute("href", `#i-${name}`);
    svg.append(use);
    return svg;
  }

  function setText(element, value) {
    if (element.textContent !== value) element.textContent = value;
  }

  function button(className, text, dataset) {
    const element = make("button", className, text);
    element.type = "button";
    Object.assign(element.dataset, dataset);
    return element;
  }

  function status(kind, text) {
    const line = make("p", `status ${kind}`);
    line.append(icon(kind), make("span", "", text));
    return line;
  }

  function showToast(message) {
    window.clearTimeout(toastTimer);
    const toast = $("#toast");
    toast.textContent = message;
    toastTimer = window.setTimeout(() => { toast.textContent = ""; }, 7000);
  }

  function announce(message) {
    $("#announcer").textContent = message;
  }

  // Sitzung

  function renderScopes() {
    $("#scope-list").replaceChildren(...data.scopes.map((scope) => {
      const input = make("input");
      input.type = "checkbox";
      input.id = `scope-${scope.id}`;
      input.dataset.scope = scope.id;
      input.checked = state.granted.has(scope.id);
      const copy = make("span");
      copy.append(make("strong", "", scope.label), make("small", "", scope.detail));
      const label = make("label", "choice");
      label.append(input, copy);
      const item = make("li");
      item.append(label);
      return item;
    }));
  }

  // Rewrites a check only when its content changes, so typing never disturbs a focused button.
  function setCheck(selector, kind, title, detail = "", action = null) {
    const item = $(selector);
    const key = JSON.stringify([kind, title, detail, action]);
    if (item.dataset.key === key) return;
    item.dataset.key = key;
    item.replaceChildren(status(kind, title));
    if (detail) item.append(make("p", "sub", detail));
    if (action) item.append(button("btn quiet", action.label, action.dataset));
  }

  function renderSetup() {
    const value = (name) => fields[name].value.trim();
    const title = value("title") || "Sitzung ohne Titel";
    document.querySelectorAll("[data-session=title]").forEach((element) => setText(element, title));
    const summary = [value("subject"), value("grade") && `Klasse ${value("grade")}`].filter(Boolean);
    setText($("[data-session=summary]"), summary.join(", "));
    setText($("[data-session=summary-planned]"), [...summary, `geplant ${state.planned} Minuten`].join(", "));

    const open = [["title", "Titel"], ["subject", "Fach"], ["goal", "Stundenziel"]].filter(([name]) => !value(name));
    if (open.length) {
      setCheck("#check-lesson", "attention", "Angaben zum Unterricht fehlen", `Offen: ${open.map(([, label]) => label).join(", ")}.`,
        { label: "Angaben ergänzen", dataset: { gotoField: open[0][0] } });
    } else {
      setCheck("#check-lesson", "ok", "Unterricht beschrieben");
    }

    const missing = CAPTURE_SCOPES.filter((id) => !state.granted.has(id));
    if (missing.length) {
      const names = missing.map((id) => `„${scopeById(id).label}“`);
      setCheck("#check-consent", "attention",
        missing.length === 1 ? `Freigabe ${names[0]} fehlt` : `Freigaben ${names.join(" und ")} fehlen`,
        `Ohne ${missing.length === 1 ? "sie" : "diese Freigaben"} startet keine Aufnahme.`,
        { label: missing.length === 1 ? "Freigabe ergänzen" : "Freigaben ergänzen", dataset: { gotoScope: missing[0] } });
    } else {
      setCheck("#check-consent", "ok", "Freigaben für die Aufnahme liegen vor");
    }

    if (state.speech === "done") setCheck("#check-speech", "ok", "Sprechprobe abgeschlossen");
    else setCheck("#check-speech", "open", "Sprechprobe steht aus", "Sie folgt im Schritt Aufnahme.", { label: "Zur Sprechprobe", dataset: { action: "goto-speech" } });

    const research = state.granted.has("research");
    const experimental = $("[name=mode][value=experimental]");
    experimental.disabled = !research;
    if (!research && state.experimental) state.experimental = false;
    $(`[name=mode][value=${state.experimental ? "experimental" : "standard"}]`).checked = true;
    setText($("#mode-hint"), research
      ? "Zeigt zusätzlich Hypothesen, die nicht validiert sind."
      : "Zeigt zusätzlich Hypothesen, die nicht validiert sind. Dafür ist die Freigabe „Forschung“ nötig.");
    setText($("#panel-mode"), state.experimental
      ? "Experimenteller Modus: Hypothesen sind gekennzeichnet und nicht validiert. In der App bleibt alles auf dem Gerät."
      : "Standardmodus: Die App zeigt nur direkte Messwerte. In der App bleibt alles auf dem Gerät.");
  }

  function setPlanned(minutes) {
    state.planned = clamp(Math.round(minutes) || 5, 5, 240);
    renderSetup();
    renderLive();
  }

  // Aufnahme

  function recordHint(missing) {
    if (state.take === "running") return "Andere Bereiche sind bis zum Ende der Aufnahme gesperrt.";
    if (state.take === "done") return "Eine Sitzung hat genau eine Aufnahme. Für einen neuen Durchlauf laden Sie die Seite neu.";
    if (!missing.length) return "Alle Voraussetzungen sind erfüllt. Kamera und Mikrofon bleiben in der Demo aus.";
    return missing[0] === "speech" ? "Zuerst die Sprechprobe abschließen" : `Zuerst die Freigabe „${scopeById(missing[0]).label}“ ergänzen`;
  }

  function renderClock() {
    const planned = state.planned * 60;
    setText($("#elapsed"), formatTime(state.elapsed));
    $("#take-fill").style.width = `${percent(state.elapsed, planned)}%`;
    const over = state.elapsed - planned;
    const text = $("#planned");
    if (state.take !== "none" && over >= 60) setText(text, `${Math.floor(over / 60)} min über der Planung`);
    else text.replaceChildren("geplant ", make("span", "mono", String(state.planned)), " min");
  }

  function renderLive() {
    const missing = state.take === "none" ? missingConditions(session()) : [];
    for (const id of [...CAPTURE_SCOPES, "speech"]) $(`#missing-${id}`).hidden = !missing.includes(id);
    $("#missing-list").hidden = missing.length === 0;

    const running = state.take === "running";
    const done = state.take === "done";
    document.documentElement.toggleAttribute("data-recording", running);
    $("#lamp").hidden = !running;
    const record = $("#record-button");
    record.hidden = done;
    record.disabled = !running && !canStart(session());
    record.classList.toggle("is-running", running);
    setText($("#record-label"), running ? "Aufnahme beenden" : "Aufnahme starten");
    setText($("#record-hint"), recordHint(missing));
    $("#take-done").hidden = !done;
    setText($("#take-done-text"), done ? `Aufnahme nach ${formatTime(state.elapsed)} beendet` : "");
    $("#to-reflect").hidden = !done;
    [...tabs, $("#more-button")].forEach((tab) => { tab.disabled = running && tab.dataset.tab !== "live"; });
    renderClock();

    const audio = data.audioReading[state.speech === "done" ? "done" : "open"];
    $("#readings").replaceChildren(...[...data.readings, audio].map((reading) => {
      const item = make("li");
      const copy = make("div");
      copy.append(make("strong", "", reading.title), make("p", "", reading.detail));
      item.append(icon(reading.kind, reading.kind), copy);
      return item;
    }));
    $("#hypothesis").hidden = !state.experimental;
  }

  function countdown(seconds, label, next) {
    const text = $("#speech-text");
    let left = seconds;
    const show = () => setText(text, `${label}, noch ${left} ${left === 1 ? "Sekunde" : "Sekunden"}`);
    show();
    const timer = window.setInterval(() => {
      left -= 1;
      if (left > 0) { show(); return; }
      window.clearInterval(timer);
      next();
    }, 1000);
  }

  function runSpeechCheck() {
    const control = $("#speech-button");
    const text = $("#speech-text");
    // aria-disabled instead of disabled keeps the keyboard focus on the button.
    if (state.speech === "idle") {
      state.speech = "speaking";
      control.setAttribute("aria-disabled", "true");
      setText(control, "Läuft");
      announce("Die simulierte Sprechprobe läuft vier Sekunden.");
      countdown(4, "Sprechen (simuliert)", () => {
        state.speech = "spoken";
        control.removeAttribute("aria-disabled");
        setText(control, "Anhören");
        setText(text, "Aufgenommen. Jetzt vollständig anhören.");
        announce("Sprechprobe aufgenommen. Hören Sie sie jetzt vollständig an.");
      });
    } else if (state.speech === "spoken") {
      state.speech = "listening";
      control.setAttribute("aria-disabled", "true");
      setText(control, "Läuft");
      countdown(4, "Wiedergabe (simuliert)", () => {
        const hadFocus = document.activeElement === control;
        state.speech = "done";
        renderSetup();
        renderLive();
        showToast("Sprechprobe simuliert abgeschlossen. Es wurde kein Ton aufgenommen.");
        if (hadFocus) ($("#missing-list li:not([hidden]) button") || $("#record-button")).focus();
      });
    }
  }

  function startTake() {
    if (!canStart(session())) return;
    pause();
    state.take = "running";
    renderLive();
    announce("Die simulierte Aufnahme läuft. Andere Bereiche sind gesperrt.");
    takeTimer = window.setInterval(() => {
      state.elapsed += TICK_SECONDS;
      renderClock();
    }, TICK_MS);
  }

  function stopTake() {
    if (state.take !== "running") return;
    window.clearInterval(takeTimer);
    state.take = "done";
    renderLive();
    $("#to-reflect").focus();
    showToast("Simulierte Aufnahme beendet. Es ist kein Video entstanden, die Reflexion zeigt ein Beispielvideo.");
  }

  // Reflexion

  function renderPosition() {
    const at = `${percent(state.position, duration)}%`;
    const time = formatTime(state.position);
    setText($("#position"), time);
    $("#playhead").style.left = at;
    const seek = $("#seek");
    seek.value = String(state.position);
    seek.setAttribute("aria-valuetext", `${time} von ${formatTime(duration)}`);
  }

  function seekTo(seconds) {
    state.position = clamp(Math.round(seconds), 0, duration);
    renderPosition();
  }

  function pause() {
    window.clearInterval(playTimer);
    state.playing = false;
    renderPlay();
  }

  function renderPlay() {
    const control = $("#play-button");
    control.setAttribute("aria-label", state.playing ? "Wiedergabe anhalten" : "Wiedergabe starten");
    control.querySelector("use").setAttribute("href", state.playing ? "#i-pause" : "#i-play");
  }

  function togglePlay() {
    if (state.playing) { pause(); return; }
    if (state.position >= duration) seekTo(0);
    state.playing = true;
    renderPlay();
    playTimer = window.setInterval(() => {
      seekTo(state.position + TICK_SECONDS);
      if (state.position >= duration) pause();
    }, TICK_MS);
  }

  function buildTimeline() {
    $("#ticks").replaceChildren(...ticks(duration).map((tick) => {
      const label = make("span", "", tick.label);
      label.style.left = `${percent(tick.at, duration)}%`;
      return label;
    }));
    $("#seek").max = String(duration);
    setText($("#duration"), `von ${formatTime(duration)}`);
    $("#lanes").replaceChildren(...questions.map((question, index) => {
      const lane = make("div", "lane");
      lane.dataset.lane = question.id;
      const label = button("lane-label", "", { question: question.id });
      label.setAttribute("aria-label", `Frage ${index + 1}: ${question.lane}`);
      label.append(make("span", "lane-number", String(index + 1)), make("span", "lane-name", question.lane));
      const track = make("div", "track");
      track.append(make("ul"), make("span", "draft"));
      lane.append(label, track);
      return lane;
    }));
    $("#question").replaceChildren(...questions.map((question, index) => {
      const option = make("option", "", `${index + 1}. ${question.title}`);
      option.value = question.id;
      return option;
    }));
  }

  function placeSpan(element, start, end) {
    element.style.left = `${percent(start, duration)}%`;
    element.style.width = `${percent(end - start, duration)}%`;
  }

  function marker(note, question) {
    const range = note.end > note.start;
    const item = make("li", range ? "mark range" : "mark");
    placeSpan(item, note.start, note.end);
    item.append(range ? make("span", "bar") : icon("moment", "moment"));
    const control = button("", "", { jump: note.id });
    control.setAttribute("aria-label", `${question.lane}, ${formatRange(note, " bis ")}: ${note.text}`);
    item.append(control);
    return item;
  }

  function renderNotes() {
    for (const question of questions) {
      const notes = state.notes.filter((note) => note.question === question.id).sort((a, b) => a.start - b.start);
      $(`[data-lane=${question.id}] ul`).replaceChildren(...notes.map((note) => marker(note, question)));
      if (question.id !== state.question) continue;
      $("#note-empty").hidden = notes.length > 0;
      $("#note-list").replaceChildren(...notes.map((note) => {
        const item = make("li");
        const jump = button("btn quiet mono", formatRange(note), { jump: note.id });
        jump.setAttribute("aria-label", `Zur Stelle ${formatRange(note, " bis ")} springen`);
        const remove = button("btn quiet", "Löschen", { remove: note.id });
        remove.setAttribute("aria-label", `Notiz ${formatRange(note, " bis ")} löschen`);
        item.append(jump, make("p", "", note.text), remove);
        return item;
      }));
    }
    $("#undo").hidden = !state.removed;
  }

  function renderQuestion() {
    const index = questions.findIndex((entry) => entry.id === state.question);
    const question = questions[index];
    document.querySelectorAll("[data-lane]").forEach((lane) => lane.classList.toggle("is-on", lane.dataset.lane === state.question));
    document.querySelectorAll("[data-question]").forEach((label) => label.setAttribute("aria-pressed", String(label.dataset.question === state.question)));
    $("#question").value = state.question;
    setText($("#question-title"), question.title);
    setText($("#question-hint"), question.prompt);
    renderNotes();
    renderDraft();
  }

  function chooseQuestion(id) {
    if (state.question === id) return;
    state.question = id;
    renderQuestion();
  }

  // Shows the in and out points of the note that is being written.
  function renderDraft() {
    const start = parseTime(noteFields.start.value);
    const end = parseTime(noteFields.end.value);
    document.querySelectorAll(".draft").forEach((draft) => {
      const visible = draft.closest("[data-lane]").dataset.lane === state.question && start !== null && start <= duration;
      draft.classList.toggle("is-visible", visible);
      if (!visible) return;
      const closed = end !== null && end > start && end <= duration;
      draft.classList.toggle("is-closed", closed);
      placeSpan(draft, start, closed ? end : start);
    });
  }

  function showErrors(errors) {
    for (const [name, input] of Object.entries(noteFields)) {
      $(`#note-${name}-error`).replaceChildren(...(errors[name] ? [icon("attention"), make("span", "", errors[name])] : []));
      if (errors[name]) input.setAttribute("aria-invalid", "true");
      else input.removeAttribute("aria-invalid");
    }
  }

  function setPoint(name) {
    noteFields[name].value = formatTime(state.position);
    const start = parseTime(noteFields.start.value);
    const end = parseTime(noteFields.end.value);
    if (name === "start" && end !== null && !(end >= start)) noteFields.end.value = "";
    const reversed = name === "end" && start !== null && end < start;
    showErrors(reversed ? { end: "Das Ende liegt vor dem Beginn." } : {});
    announce(`${name === "start" ? "Beginn" : "Ende"} auf ${formatTime(state.position)} gesetzt.${reversed ? " Das Ende liegt vor dem Beginn." : ""}`);
    renderDraft();
  }

  function saveNote() {
    if (!state.granted.has("reflection")) return;
    const start = parseTime(noteFields.start.value) ?? state.position;
    const end = parseTime(noteFields.end.value);
    const entry = { text: noteFields.text.value, author: noteFields.author.value, start, end, duration };
    const errors = noteErrors(entry);
    showErrors(errors);
    const first = Object.keys(noteFields).find((name) => errors[name]);
    if (first) { noteFields[first].focus(); return; }
    state.notes.push({ id: `own${state.nextNote}`, question: state.question, start, end: end ?? start, text: entry.text.trim() });
    state.nextNote += 1;
    state.removed = null;
    for (const name of ["text", "start", "end"]) noteFields[name].value = "";
    renderNotes();
    renderDraft();
    renderSharing();
    showToast("Notiz in die Zeitleiste gesetzt. Die Demo speichert sie nicht dauerhaft.");
  }

  function jumpTo(id) {
    const note = state.notes.find((entry) => entry.id === id);
    if (!note) return;
    seekTo(note.start);
    chooseQuestion(note.question);
    announce(`Position ${formatTime(note.start)}`);
  }

  function removeNote(id) {
    state.removed = state.notes.find((note) => note.id === id);
    state.notes = state.notes.filter((note) => note.id !== id);
    renderNotes();
    renderSharing();
    announce("Notiz gelöscht.");
    $("#undo button").focus();
  }

  function undoRemove() {
    if (!state.removed) return;
    const { id, question } = state.removed;
    state.notes.push(state.removed);
    state.removed = null;
    state.question = question;
    renderQuestion();
    renderSharing();
    announce("Notiz wiederhergestellt.");
    $(`#note-list [data-jump=${id}]`).focus();
  }

  function renderSharing() {
    const allowed = state.granted.has("reflection");
    $("#note-blocked").hidden = allowed;
    $("#note-fields").disabled = !allowed;
    document.querySelectorAll(".set-points button").forEach((control) => { control.disabled = !allowed; });

    const blockers = shareBlockers(session());
    $("#grants").replaceChildren(...requiredShareScopes(session()).map((id) => {
      const missing = blockers.includes(id);
      const item = make("li");
      item.append(make("span", "", scopeById(id).label), status(missing ? "attention" : "ok", missing ? "fehlt" : "liegt vor"));
      return item;
    }));
    $("#edit-grants").hidden = blockers.length === 0;
    $("#share-button").disabled = blockers.length > 0;
    const names = blockers.map((id) => scopeById(id).label);
    setText($("#share-hint"), blockers.length
      ? `Gesperrt: Es ${blockers.length === 1 ? "fehlt" : "fehlen"} ${new Intl.ListFormat("de").format(names)}.`
      : "Simuliert: Die Demo erzeugt keine Datei und gibt nichts weiter.");
  }

  function renderStatic() {
    $("#package").replaceChildren(...data.packageFiles.map(([name, detail]) => {
      const row = make("div");
      row.append(make("dt", "mono", name), make("dd", "", detail));
      return row;
    }));
    $("#topics").replaceChildren(...data.topics.map((topic, index) => {
      const entry = make("details", "disclosure");
      entry.open = index === 0;
      const summary = make("summary");
      const copy = make("span");
      copy.append(make("strong", "", topic.title), make("small", "", topic.summary));
      summary.append(copy, icon("chevron"));
      entry.append(summary, ...topic.paragraphs.map((paragraph) => make("p", "", paragraph)));
      return entry;
    }));
  }

  // Navigation

  function showView(name, moveFocus = true) {
    const next = views.find((view) => view.dataset.view === name) || views[0];
    const id = next.dataset.view;
    views.forEach((view) => { view.hidden = view !== next; });
    tabs.forEach((tab) => {
      if (tab.dataset.tab === id) tab.setAttribute("aria-current", "page");
      else tab.removeAttribute("aria-current");
    });
    const lookup = tabs.find((tab) => tab.dataset.tab === id && tab.closest("#more-menu"));
    const more = $("#more-button");
    setText(more, lookup ? lookup.textContent : "Mehr");
    more.classList.toggle("is-on", Boolean(lookup));
    more.setAttribute("aria-label", lookup ? `${lookup.textContent} ist geöffnet, mehr Bereiche` : "Mehr: Referenz und Info");
    if ($("#more-menu").matches(":popover-open")) $("#more-menu").hidePopover();
    document.documentElement.dataset.surface = id === "live" ? "night" : "day";
    if (id !== "reflect") pause();
    if (!moveFocus) return;
    window.scrollTo(0, 0);
    next.querySelector("h1").focus({ preventScroll: true });
  }

  function goTo(name) {
    if (state.take === "running") return;
    if (location.hash !== `#${name}`) history.pushState(null, "", `#${name}`);
    showView(name);
  }

  function goToElement(view, element) {
    goTo(view);
    element.scrollIntoView({ block: "center" });
    element.focus({ preventScroll: true });
  }

  const actions = {
    "duration-down": () => { setPlanned(state.planned - 5); fields.duration.value = String(state.planned); },
    "duration-up": () => { setPlanned(state.planned + 5); fields.duration.value = String(state.planned); },
    "goto-live": () => goTo("live"),
    "goto-reflect": () => goTo("reflect"),
    "goto-speech": () => goToElement("live", $("#speech-button")),
    "edit-grants": () => goToElement("setup", $(`#scope-${shareBlockers(session())[0]}`)),
    speech: runSpeechCheck,
    record: () => { if (state.take === "running") $("#stop-dialog").showModal(); else startTake(); },
    play: togglePlay,
    "set-start": () => setPoint("start"),
    "set-end": () => setPoint("end"),
    undo: undoRemove,
    share: () => showToast("Simuliert: In der App öffnet sich jetzt die Systemauswahl. Hier ist keine Datei entstanden."),
  };

  document.addEventListener("click", (event) => {
    const control = event.target.closest("button");
    if (!control) return;
    const { tab, action, gotoScope, gotoField, question, jump, remove } = control.dataset;
    if (tab) goTo(tab);
    else if (gotoScope) goToElement("setup", $(`#scope-${gotoScope}`));
    else if (gotoField) goToElement("setup", fields[gotoField]);
    else if (question) chooseQuestion(question);
    else if (jump) jumpTo(jump);
    else if (remove) removeNote(remove);
    else if (action) actions[action]();
  });

  $("#scope-list").addEventListener("change", (event) => {
    const { scope } = event.target.dataset;
    if (event.target.checked) state.granted.add(scope);
    else state.granted.delete(scope);
    renderSetup();
    renderLive();
    renderNotes();
    renderSharing();
  });
  document.querySelectorAll("[name=mode]").forEach((input) => input.addEventListener("change", () => {
    state.experimental = input.value === "experimental";
    renderSetup();
    renderLive();
    renderSharing();
  }));
  for (const name of ["title", "subject", "grade", "goal"]) fields[name].addEventListener("input", renderSetup);
  fields.duration.addEventListener("change", () => { setPlanned(Number(fields.duration.value)); fields.duration.value = String(state.planned); });

  $("#stop-dialog").addEventListener("close", (event) => {
    if (event.target.returnValue === "stop") stopTake();
    event.target.returnValue = "";
  });

  $("#question").addEventListener("change", (event) => chooseQuestion(event.target.value));
  $("#seek").addEventListener("input", (event) => seekTo(Number(event.target.value)));
  $("#note-form").addEventListener("submit", (event) => { event.preventDefault(); saveNote(); });
  noteFields.start.addEventListener("input", renderDraft);
  noteFields.end.addEventListener("input", renderDraft);

  // A click or a horizontal drag anywhere on the lanes moves the playhead; vertical swipes keep scrolling the page.
  const lanes = $("#lanes");
  const seekToPointer = (event) => {
    const box = $(".track").getBoundingClientRect();
    seekTo(((event.clientX - box.left) / box.width) * duration);
  };
  lanes.addEventListener("pointerdown", (event) => {
    if (event.button === 0 && !event.target.closest("button")) lanes.setPointerCapture(event.pointerId);
  });
  lanes.addEventListener("pointermove", (event) => { if (lanes.hasPointerCapture(event.pointerId)) seekToPointer(event); });
  lanes.addEventListener("click", (event) => { if (!event.target.closest("button")) seekToPointer(event); });

  window.addEventListener("hashchange", () => {
    const name = location.hash.slice(1);
    if (!views.some((view) => view.dataset.view === name)) return;
    if (state.take === "running") { history.replaceState(null, "", "#live"); return; }
    showView(name);
  });

  buildTimeline();
  renderStatic();
  renderScopes();
  renderSetup();
  renderLive();
  renderPosition();
  renderQuestion();
  renderSharing();
  showView(location.hash.slice(1), false);
})();
