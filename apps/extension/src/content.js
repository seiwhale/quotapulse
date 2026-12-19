(() => {
  const MAX_TEXT_CHARS = 64000;

  function readVisiblePageSnapshot() {
    const rawText = document.body && typeof document.body.innerText === 'string'
      ? document.body.innerText
      : '';
    return {
      url: window.location.href,
      text: rawText.slice(0, MAX_TEXT_CHARS),
    };
  }

  if (!globalThis.__quotaPulseContentLoaded) {
    globalThis.__quotaPulseContentLoaded = true;

    chrome.runtime.onMessage.addListener((message, _sender, sendResponse) => {
      if (message && message.type === 'QUOTAPULSE_EXTRACT_NOW') {
        sendResponse(readVisiblePageSnapshot());
      }
      return false;
    });
  }

  function sendPassiveCapture() {
    const snapshot = readVisiblePageSnapshot();
    if (!snapshot.text.trim()) return;
    try {
      chrome.runtime.sendMessage(
        {
          type: 'QUOTAPULSE_PAGE_TEXT',
          trigger: 'passive',
          url: snapshot.url,
          text: snapshot.text,
        },
        () => {
          void chrome.runtime.lastError;
        },
      );
    } catch {
      // Ignore extension context invalidation during reloads.
    }
  }

  // Wait briefly for SPA hydration before passive capture.
  window.setTimeout(sendPassiveCapture, 1500);
})();
