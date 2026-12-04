/* global APP_CONFIG, msal */
function showError(msg) {
  console.error(msg);
  const el = document.getElementById("error");
  el.textContent = `Error: ${msg}`;
  el.hidden = false;
}
window.addEventListener("error", (e) => showError(e.message));
window.addEventListener("unhandledrejection", (e) => showError(e.reason && (e.reason.errorMessage || e.reason.message) || e.reason));
const cfg = window.APP_CONFIG;
const scope = `api://${cfg.clientId}/access_as_user`;

// ---------- Google Analytics 4 ----------
window.dataLayer = window.dataLayer || [];
function gtag() { window.dataLayer.push(arguments); }
if (cfg.gaMeasurementId) {
  const s = document.createElement("script");
  s.async = true;
  s.src = `https://www.googletagmanager.com/gtag/js?id=${cfg.gaMeasurementId}`;
  document.head.appendChild(s);
  gtag("js", new Date());
  gtag("config", cfg.gaMeasurementId);
}

// ---------- Microsoft Entra ID sign-in ----------
const msalApp = new msal.PublicClientApplication({
  auth: {
    clientId: cfg.clientId,
    authority: `https://login.microsoftonline.com/${cfg.tenantId}`,
    redirectUri: window.location.origin + "/",
  },
  cache: { cacheLocation: "sessionStorage" },
});

const $ = (id) => document.getElementById(id);

async function getToken() {
  const account = msalApp.getActiveAccount();
  try {
    const result = await msalApp.acquireTokenSilent({ scopes: [scope], account });
    return result.accessToken;
  } catch (err) {
    await msalApp.acquireTokenRedirect({ scopes: [scope] });
  }
}

async function api(path, options = {}) {
  const token = await getToken();
  const resp = await fetch(`${cfg.apiUrl}/api${path}`, {
    ...options,
    headers: { ...(options.headers || {}), Authorization: `Bearer ${token}` },
  });
  if (!resp.ok) throw new Error(`${resp.status} ${await resp.text()}`);
  return resp.json();
}

function showSignedIn(account) {
  $("user-name").textContent = account.name || account.username;
  $("sign-in").hidden = true;
  $("sign-out").hidden = false;
  $("signed-out").hidden = true;
  $("signed-in").hidden = false;
  loadGallery();
}

// ---------- Gallery ----------
async function loadGallery() {
  const photos = await api("/photos");
  const gallery = $("gallery");
  gallery.innerHTML = "";
  $("photo-count").textContent = `${photos.length} photo${photos.length === 1 ? "" : "s"}`;
  if (photos.length === 0) {
    gallery.textContent = "No photos yet.";
    return;
  }
  for (const p of photos) {
    const card = document.createElement("figure");
    if (p.status === "ready") {
      const link = document.createElement("a");
      link.href = p.originalUrl;
      link.target = "_blank";
      const img = document.createElement("img");
      img.src = p.thumbUrl;
      img.alt = p.caption || "photo";
      link.appendChild(img);
      card.appendChild(link);
    } else {
      const ph = document.createElement("div");
      ph.className = "placeholder";
      ph.textContent = p.status === "failed" ? "processing failed" : "creating thumbnail…";
      card.appendChild(ph);
    }
    const caption = document.createElement("figcaption");
    caption.textContent = p.caption || "";
    const del = document.createElement("button");
    del.textContent = "Delete";
    del.onclick = async () => {
      await api(`/photos/${p.id}`, { method: "DELETE" });
      gtag("event", "delete_photo");
      loadGallery();
    };
    caption.appendChild(del);
    card.appendChild(caption);
    gallery.appendChild(card);
  }
  // Thumbnails are made asynchronously by the AWS Lambda: refresh until ready.
  if (photos.some((p) => p.status === "uploading")) setTimeout(loadGallery, 3000);
}

$("upload-form").addEventListener("submit", async (e) => {
  e.preventDefault();
  const file = $("file").files[0];
  if (!file) return;
  const status = $("upload-status");
  try {
    status.textContent = "Uploading…";
    const { uploadUrl } = await api("/photos", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ contentType: file.type, caption: $("caption").value }),
    });
    const put = await fetch(uploadUrl, {
      method: "PUT",
      headers: { "Content-Type": file.type },
      body: file,
    });
    if (!put.ok) throw new Error(`S3 upload failed: ${put.status}`);
    gtag("event", "upload_photo", { file_type: file.type, file_size_kb: Math.round(file.size / 1024) });
    status.textContent = "Uploaded.";
    e.target.reset();
    loadGallery();
  } catch (err) {
    status.textContent = `Error: ${err.message}`;
  }
});

$("sign-in").onclick = () =>
  msalApp.loginRedirect({ scopes: [scope] }).catch((err) => showError(err.errorMessage || err.message));
$("sign-out").onclick = () => msalApp.logoutRedirect();

msalApp.handleRedirectPromise().then((result) => {
  if (result && result.account) {
    msalApp.setActiveAccount(result.account);
    gtag("event", "login", { method: "entra_id" });
  }
  const account = msalApp.getActiveAccount() || msalApp.getAllAccounts()[0];
  if (account) {
    msalApp.setActiveAccount(account);
    showSignedIn(account);
  }
}).catch((err) => showError(err.errorMessage || err.message));
