(async () => {
  const dot = document.getElementById("dot");
  const status = document.getElementById("status");
  const detail = document.getElementById("detail");

  try {
    const res = await fetch("http://127.0.0.1:17924/health");
    if (res.ok) {
      dot.classList.add("ok");
      status.textContent = "Connected to Motch";
      detail.textContent = "Album art, exact timestamps, scrubbing, and playback controls are active.";
      return;
    }
  } catch (_) {}

  dot.classList.add("err");
  status.textContent = "Motch not running";
  detail.textContent = "Open Motch.app on your Mac to start syncing browser music.";
})();
