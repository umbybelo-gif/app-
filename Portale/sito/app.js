"use strict";

const { url, key, studio } = window.CIAK;
const $ = (id) => document.getElementById(id);
const SESSION = "ciak-session";

// ------------------------------------------------------------ Sessione

let session = null;
let refreshing = null;

function loadSession() {
  try { return JSON.parse(sessionStorage.getItem(SESSION) || localStorage.getItem(SESSION)); } catch { return null; }
}

function saveSession(data, remember) {
  session = {
    access: data.access_token,
    refresh: data.refresh_token,
    expires: Date.now() + (data.expires_in - 60) * 1000,
    remember
  };
  (remember ? localStorage : sessionStorage).setItem(SESSION, JSON.stringify(session));
}

function clearSession() {
  session = null;
  localStorage.removeItem(SESSION);
  sessionStorage.removeItem(SESSION);
}

class SignedOut extends Error {}

async function auth(path, body, token) {
  const response = await fetch(`${url}/auth/v1/${path}`, {
    method: "POST",
    headers: { apikey: key, "Content-Type": "application/json", ...(token && { Authorization: `Bearer ${token}` }) },
    body: JSON.stringify(body)
  });
  const data = await response.json().catch(() => ({}));
  if (!response.ok) throw Object.assign(new Error("auth"), { status: response.status });
  return data;
}

async function accessToken() {
  if (!session) throw new SignedOut();
  if (Date.now() < session.expires) return session.access;
  // Una sola richiesta alla volta: il token di rinnovo vale per un solo uso.
  refreshing ??= auth("token?grant_type=refresh_token", { refresh_token: session.refresh })
    .then((data) => saveSession(data, session.remember))
    .catch((error) => {
      if (error.status >= 400 && error.status < 500 && error.status !== 429) { clearSession(); throw new SignedOut(); }
      throw error;
    })
    .finally(() => { refreshing = null; });
  await refreshing;
  return session.access;
}

async function api(path, options = {}) {
  const response = await fetch(`${url}${path}`, {
    ...options,
    headers: { apikey: key, Authorization: `Bearer ${await accessToken()}`, "Content-Type": "application/json", ...options.headers }
  });
  if (response.status === 401) { clearSession(); throw new SignedOut(); }
  if (!response.ok) throw Object.assign(new Error("api"), { status: response.status });
  const text = await response.text();
  return text ? JSON.parse(text) : null;
}

// ------------------------------------------------------------ Accesso

let pendingEmail = "";

function showLogin(message = "") {
  $("detail").close();
  $("portal").hidden = true;
  $("login").hidden = false;
  $("email-form").hidden = false;
  $("code-form").hidden = true;
  $("login-message").textContent = message;
}

async function busy(form, work) {
  const buttons = form.querySelectorAll("button");
  buttons.forEach((b) => { b.disabled = true; });
  try { await work(); } finally { buttons.forEach((b) => { b.disabled = false; }); }
}

$("email-form").addEventListener("submit", (event) => {
  event.preventDefault();
  busy(event.target, async () => {
    pendingEmail = $("email").value.trim().toLowerCase();
    $("login-message").textContent = "";
    try {
      await auth("otp", { email: pendingEmail, create_user: true });
    } catch (error) {
      if (error.status === 429) { $("login-message").textContent = "Hai chiesto troppi codici. Aspetta un minuto e riprova."; return; }
      if (!error.status || error.status >= 500) { $("login-message").textContent = "Il codice non è partito. Controlla la connessione e riprova."; return; }
      // Indirizzo non abilitato: si risponde come agli altri, per non rivelare chi è cliente.
    }
    $("code-hint").textContent = `Se ${pendingEmail} è abilitato, riceverai un codice entro un minuto. Controlla anche lo spam.`;
    $("email-form").hidden = true;
    $("code-form").hidden = false;
    $("code").value = "";
    $("code").focus();
  });
});

$("code-form").addEventListener("submit", (event) => {
  event.preventDefault();
  busy(event.target, async () => {
    $("login-message").textContent = "";
    try {
      const data = await auth("verify", { type: "email", email: pendingEmail, token: $("code").value.replace(/\s/g, "") });
      saveSession(data, $("remember").checked);
    } catch (error) {
      $("login-message").textContent = error.status >= 400 && error.status < 500 && error.status !== 429
        ? "Codice errato o scaduto. Ricontrollalo, oppure chiedine un altro."
        : "Non riesco a verificare il codice adesso. Riprova tra poco.";
      return;
    }
    await openPortal();
  });
});

$("back").addEventListener("click", () => showLogin());

$("logout").addEventListener("click", async () => {
  const token = session?.access;
  clearSession();
  posts = []; feedback = []; clients = [];
  showLogin();
  if (token) await auth("logout?scope=local", {}, token).catch(() => {});
});

// ------------------------------------------------------------ Dati

let clients = [];
let posts = [];
let feedback = [];
let clientID = null;
let month = new Date(new Date().getFullYear(), new Date().getMonth(), 1);

async function openPortal() {
  $("login").hidden = true;
  $("portal").hidden = false;
  $("notice").textContent = clients.length ? "" : "Carico…";
  try {
    [clients, posts, feedback] = await Promise.all([
      api("/rest/v1/portal_clients?select=id,name&order=name"),
      api("/rest/v1/portal_posts?select=*&order=publish_at.asc.nullslast"),
      api("/rest/v1/portal_feedback?select=*&order=created_at")
    ]);
    $("notice").textContent = clients.length ? "" : "Il tuo indirizzo non è collegato a nessun progetto. Se pensi sia un errore, scrivi a chi ti segue.";
    if (!clients.some((c) => c.id === clientID)) clientID = clients[0]?.id ?? null;
    render();
  } catch (error) { failed(error, $("notice")); }
}

function failed(error, place) {
  if (error instanceof SignedOut) showLogin("La sessione è scaduta. Entra di nuovo.");
  else place.textContent = "Qualcosa non ha funzionato. Controlla la connessione e riprova.";
}

/** L'ultima risposta che riguarda la versione attuale del contenuto. */
const answer = (post) => feedback.filter((f) => f.post_id === post.id && f.post_version === post.version).at(-1);

function state(post) {
  if (post.status === "published") return ["Pubblicato", "t-ok"];
  const last = answer(post);
  if (last?.kind === "approved") return ["Approvato", "t-ok"];
  if (last) return ["Modifiche richieste", "t-work"];
  if (post.preview_path) return ["Da approvare", "t-todo"];
  return [{ toShoot: "Da girare", shot: "Girato" }[post.status] ?? "In lavorazione", "t-none"];
}

// ------------------------------------------------------------ Vista

const DAY = new Intl.DateTimeFormat("it-IT", { weekday: "short", day: "numeric", month: "long" });
const WHEN = new Intl.DateTimeFormat("it-IT", { weekday: "long", day: "numeric", month: "long", hour: "2-digit", minute: "2-digit" });
const MONTH = new Intl.DateTimeFormat("it-IT", { month: "long", year: "numeric" });
const dayKey = (d) => `${d.getFullYear()}-${d.getMonth()}-${d.getDate()}`;

// Sempre textContent, mai HTML: i testi arrivano da fuori.
function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function row(post) {
  const [label, tone] = state(post);
  const button = el("button", `row ${tone}`);
  const when = post.publish_at ? DAY.format(new Date(post.publish_at)) : "Data da decidere";
  button.append(el("strong", "", post.title), el("span", "state", label),
    el("small", "", [when, post.platform].filter(Boolean).join(", ")));
  button.addEventListener("click", () => openDetail(post.id));
  return button;
}

function render() {
  const client = clients.find((c) => c.id === clientID);
  $("client-name").textContent = client?.name ?? "";
  const select = $("client-select");
  select.hidden = clients.length < 2;
  select.replaceChildren(...clients.map((c) => Object.assign(el("option", "", c.name), { value: c.id, selected: c.id === clientID })));

  const mine = posts.filter((p) => p.client_id === clientID);
  const todo = mine.filter((p) => state(p)[1] === "t-todo");
  $("todo-section").hidden = !todo.length;
  $("todo").replaceChildren(...todo.map(row));
  const undated = mine.filter((p) => !p.publish_at);
  $("undated-section").hidden = !undated.length;
  $("undated").replaceChildren(...undated.map(row));
  renderMonth(mine.filter((p) => p.publish_at));
}

function renderMonth(dated) {
  $("month-name").textContent = MONTH.format(month);
  const byDay = Map.groupBy ? Map.groupBy(dated, (p) => dayKey(new Date(p.publish_at)))
    : dated.reduce((map, p) => { const k = dayKey(new Date(p.publish_at)); map.set(k, [...(map.get(k) ?? []), p]); return map; }, new Map());

  const cells = ["lun", "mar", "mer", "gio", "ven", "sab", "dom"].map((d) => el("div", "weekday", d));
  const offset = (month.getDay() + 6) % 7;
  const days = new Date(month.getFullYear(), month.getMonth() + 1, 0).getDate();
  const inMonth = [];
  for (let i = 0; i < Math.ceil((offset + days) / 7) * 7; i++) {
    const date = new Date(month.getFullYear(), month.getMonth(), i - offset + 1);
    const inside = date.getMonth() === month.getMonth();
    const cell = el("div", `day${inside ? "" : " out"}${dayKey(date) === dayKey(new Date()) ? " today" : ""}`);
    if (inside) {
      cell.append(el("span", "number", String(date.getDate())));
      for (const post of byDay.get(dayKey(date)) ?? []) {
        inMonth.push(post);
        const chip = el("button", `chip ${state(post)[1]}`, post.title);
        chip.title = `${post.title}: ${state(post)[0]}`;
        chip.addEventListener("click", () => openDetail(post.id));
        cell.append(chip);
      }
    }
    cells.push(cell);
  }
  $("calendar").replaceChildren(...cells);
  $("month-list").replaceChildren(...(inMonth.length ? inMonth.map(row) : [el("p", "meta", "Nessun contenuto in programma questo mese.")]));
}

$("client-select").addEventListener("change", (event) => { clientID = event.target.value; render(); });
$("prev").addEventListener("click", () => { month = new Date(month.getFullYear(), month.getMonth() - 1, 1); render(); });
$("next").addEventListener("click", () => { month = new Date(month.getFullYear(), month.getMonth() + 1, 1); render(); });

// ------------------------------------------------------------ Dettaglio

let openID = null;

async function openDetail(id) {
  openID = id;
  renderDetail();
  $("comment").value = "";
  $("feedback-message").textContent = "";
  $("detail").showModal();
  $("detail").scrollTop = 0;

  const post = posts.find((p) => p.id === id);
  $("video").replaceChildren();
  if (!post.preview_path) return;
  $("video").append(el("p", "", "Carico il video…"));
  try {
    const path = post.preview_path.split("/").map(encodeURIComponent).join("/");
    // Il link vale dieci minuti: se viene inoltrato smette di funzionare.
    const { signedURL } = await api(`/storage/v1/object/sign/previews/${path}`, { method: "POST", body: JSON.stringify({ expiresIn: 600 }) });
    if (openID !== id) return;
    const video = Object.assign(el("video"), { controls: true, playsInline: true, preload: "metadata", src: `${url}/storage/v1${signedURL}` });
    video.addEventListener("error", () => {
      if (openID === id) $("video").replaceChildren(el("p", "", "Il video non si apre o il link è scaduto. Chiudi e riapri questo contenuto."));
    });
    $("video").replaceChildren(video);
  } catch (error) {
    if (error instanceof SignedOut) failed(error);
    else if (openID === id) $("video").replaceChildren(el("p", "", "Il video non è disponibile adesso. Riprova tra poco."));
  }
}

function renderDetail() {
  const post = posts.find((p) => p.id === openID);
  const [label] = state(post);
  $("detail-title").textContent = post.title;
  $("detail-caption").textContent = post.caption;
  $("detail-meta").textContent = [post.publish_at ? WHEN.format(new Date(post.publish_at)) : "Data da decidere", post.platform, label].filter(Boolean).join(", ");
  $("history").replaceChildren(...feedback.filter((f) => f.post_id === post.id).map((f) => {
    const note = el("div", `note ${f.kind === "approved" ? "t-ok" : "t-work"}`);
    const old = f.post_version === post.version ? "" : ", su una versione precedente";
    note.append(el("small", "", `${f.author_email}, ${DAY.format(new Date(f.created_at))}${old}`),
      document.createTextNode(f.kind === "approved" ? "Approvato" : f.comment));
    return note;
  }));
  $("feedback").hidden = post.status === "published" || !post.preview_path;
  $("approve").hidden = answer(post)?.kind === "approved";
}

async function respond(kind, comment) {
  const post = posts.find((p) => p.id === openID);
  $("feedback-message").textContent = "";
  await busy($("feedback"), async () => {
    try {
      await api("/rest/v1/portal_feedback", {
        method: "POST",
        headers: { Prefer: "return=minimal" },
        body: JSON.stringify({ post_id: post.id, post_version: post.version, kind, comment })
      });
      $("comment").value = "";
      feedback = await api("/rest/v1/portal_feedback?select=*&order=created_at");
      renderDetail();
      render();
      $("feedback-message").textContent = kind === "approved" ? "Approvato, grazie." : "Richiesta inviata, grazie.";
    } catch (error) {
      if (error.status === 403) $("feedback-message").textContent = "Il contenuto è stato aggiornato nel frattempo. Ricarica la pagina e guarda la versione nuova.";
      else failed(error, $("feedback-message"));
    }
  });
}

$("approve").addEventListener("click", () => respond("approved", ""));
$("feedback").addEventListener("submit", (event) => {
  event.preventDefault();
  const comment = $("comment").value.trim();
  if (comment) respond("changes", comment);
  else { $("feedback-message").textContent = "Scrivi cosa vuoi cambiare."; $("comment").focus(); }
});
$("close").addEventListener("click", () => $("detail").close());
$("detail").addEventListener("close", () => { openID = null; $("video").replaceChildren(); });

// ------------------------------------------------------------ Avvio

document.querySelectorAll(".studio").forEach((node) => { node.textContent = studio; });
session = loadSession();
if (session) openPortal(); else showLogin();
