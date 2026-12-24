(() => {
  const BRIDGE_URL = "http://127.0.0.1:17924";
  const UPDATE_INTERVAL_MS = 1200;
  const COMMAND_POLL_MS = 300;

  let lastPayloadKey = "";
  let bridgeReachable = true;
  let lastFailTime = 0;

  function detectBrowserName() {
    const ua = navigator.userAgent;
    if (navigator.brave) return "Brave Browser";
    if (ua.includes("Edg/")) return "Microsoft Edge";
    if (ua.includes("OPR/")) return "Opera";
    if (ua.includes("Vivaldi")) return "Vivaldi";
    if (ua.includes("Chrome/")) return "Google Chrome";
    if (ua.includes("Safari/")) return "Safari";
    return "Browser";
  }

  function detectSite() {
    const host = location.hostname;
    if (host.includes("music.youtube.com")) return "YT Music";
    if (host.includes("open.spotify.com")) return "Spotify Web";
    return "YouTube";
  }

  function findMediaElement() {
    const media = Array.from(document.querySelectorAll("video, audio"));
    // Prefer an element that is currently playing or has a valid duration.
    const playing = media.find((m) => !m.paused && m.readyState >= 2 && m.duration > 0);
    if (playing) return playing;
    return media.find((m) => m.duration > 0 && Number.isFinite(m.duration)) || media[0] || null;
  }

  function pickBestArtwork(ms) {
    if (ms && Array.isArray(ms.artwork) && ms.artwork.length > 0) {
      // Choose the largest square/high-res artwork URL provided by MediaSession.
      const sorted = [...ms.artwork].sort((a, b) => {
        const aw = parseInt((a.sizes || "0").split("x")[0], 10) || 0;
        const bw = parseInt((b.sizes || "0").split("x")[0], 10) || 0;
        return bw - aw;
      });
      if (sorted[0]?.src) return sorted[0].src;
    }

    // Fallback to YouTube thumbnail from video ID.
    try {
      const url = new URL(location.href);
      const videoID = url.searchParams.get("v");
      if (videoID) return `https://i.ytimg.com/vi/${videoID}/hqdefault.jpg`;
    } catch (_) {}

    return null;
  }

  function readMetadata(media) {
    const host = location.hostname;
    if (host.includes("youtube.com") && !host.includes("music.youtube.com") && !location.pathname.startsWith("/watch")) {
      return null;
    }

    const ms = navigator.mediaSession && navigator.mediaSession.metadata;
    let title = (ms && ms.title) ? ms.title.trim() : "";
    let artist = (ms && ms.artist) ? ms.artist.trim() : "";
    let album = (ms && ms.album) ? ms.album.trim() : "";

    // DOM fallback if MediaSession hasn't populated yet.
    if (!title) {
      const cleaned = document.title
        .replace(/^\(\d+\)\s+/, "")
        .replace(/\s*[-|—]\s*YouTube Music$/i, "")
        .replace(/\s*[-|]\s*YouTube$/i, "")
        .trim();
      if (!cleaned || /^youtube music$/i.test(cleaned) || /^youtube$/i.test(cleaned)) {
        return null;
      }
      const sep = cleaned.indexOf(" - ");
      if (sep > 0) {
        title = cleaned.slice(0, sep).trim();
        artist = cleaned.slice(sep + 3).trim();
      } else {
        title = cleaned;
      }
    }

    if (!title) return null;

    const isPlaying = media ? !media.paused && !media.ended : false;
    const duration = media && Number.isFinite(media.duration) && media.duration > 0 ? media.duration : 0;
    const elapsed = media && Number.isFinite(media.currentTime) && media.currentTime >= 0 ? media.currentTime : 0;

    return {
      site: detectSite(),
      title,
      artist,
      album,
      artworkURL: pickBestArtwork(ms),
      duration: Math.round(duration * 10) / 10,
      elapsed: Math.round(elapsed * 10) / 10,
      isPlaying,
      url: location.href,
      browser: detectBrowserName()
    };
  }

  async function postUpdate(force = false) {
    if (!bridgeReachable && Date.now() - lastFailTime < 5000) return;

    const media = findMediaElement();
    const payload = readMetadata(media);
    if (!payload) return;

    const key = `${payload.title}|${payload.artist}|${payload.isPlaying}|${Math.floor(payload.elapsed)}|${Math.floor(payload.duration)}`;
    if (!force && key === lastPayloadKey) return;
    lastPayloadKey = key;

    try {
      const res = await fetch(`${BRIDGE_URL}/now-playing`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(payload)
      });
      bridgeReachable = res.ok;
      if (!res.ok) lastFailTime = Date.now();
    } catch (_) {
      bridgeReachable = false;
      lastFailTime = Date.now();
    }
  }

  function clickFirst(selectors) {
    for (const sel of selectors) {
      const el = document.querySelector(sel);
      if (el) {
        el.click();
        return true;
      }
    }
    return false;
  }

  function executeCommand(command) {
    const media = findMediaElement();
    if (command === "playpause") {
      if (media) {
        if (media.paused) {
          media.play().catch(() => {});
        } else {
          media.pause();
        }
        setTimeout(() => postUpdate(true), 120);
        return;
      }
      clickFirst([
        "#play-pause-button",
        ".ytp-play-button",
        '[data-testid="control-button-playpause"]'
      ]);
      setTimeout(() => postUpdate(true), 150);
    } else if (command === "next") {
      clickFirst([
        ".next-button",
        "ytmusic-player-bar .next-button",
        ".ytp-next-button",
        '[data-testid="control-button-skip-forward"]'
      ]);
      setTimeout(() => postUpdate(true), 400);
    } else if (command === "previous") {
      if (media && media.currentTime > 4) {
        media.currentTime = 0;
        setTimeout(() => postUpdate(true), 150);
        return;
      }
      clickFirst([
        ".previous-button",
        "ytmusic-player-bar .previous-button",
        ".ytp-prev-button",
        '[data-testid="control-button-skip-back"]'
      ]);
      setTimeout(() => postUpdate(true), 400);
    } else if (command.startsWith("seek:")) {
      const seconds = parseFloat(command.slice(5));
      if (media && Number.isFinite(seconds) && seconds >= 0) {
        media.currentTime = Math.min(media.duration || seconds, seconds);
        setTimeout(() => postUpdate(true), 120);
      }
    }
  }

  async function pollCommands() {
    if (!bridgeReachable && Date.now() - lastFailTime < 5000) return;
    try {
      const res = await fetch(`${BRIDGE_URL}/command`);
      if (!res.ok) return;
      const data = await res.json();
      if (data && data.command) {
        executeCommand(data.command);
      }
      bridgeReachable = true;
    } catch (_) {
      bridgeReachable = false;
      lastFailTime = Date.now();
    }
  }

  function clearTrack() {
    if (navigator.sendBeacon) {
      navigator.sendBeacon(`${BRIDGE_URL}/clear`, "{}");
    }
  }

  // Send immediate updates when playback state changes.
  ["play", "pause", "seeked", "loadedmetadata", "ended"].forEach((evt) => {
    document.addEventListener(evt, () => postUpdate(true), true);
  });

  window.addEventListener("beforeunload", clearTrack);

  // Low-frequency heartbeat keeps progress bar synced cleanly.
  setInterval(() => {
    const media = findMediaElement();
    if (media && !media.paused) {
      postUpdate(false);
    }
  }, UPDATE_INTERVAL_MS);

  setInterval(() => {
    if (document.visibilityState === "visible" || !findMediaElement()?.paused) {
      pollCommands();
    }
  }, COMMAND_POLL_MS);

  // Initial sync shortly after load.
  setTimeout(() => postUpdate(true), 800);
})();
