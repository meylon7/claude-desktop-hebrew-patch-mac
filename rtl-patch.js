// CLAUDE_RTL_HEBREW_PATCH_START
// Injected via Chrome DevTools Protocol — Page.addScriptToEvaluateOnNewDocument
// Runs in every renderer before any page script executes.
(function () {
  if (typeof document === "undefined") return;
  if (window.__claudeRtlHebrewPatchInstalled) return;
  window.__claudeRtlHebrewPatchInstalled = true;

  // RTL character ranges: Hebrew, Arabic, Arabic Supplement, Arabic Extended-A, Hebrew Presentation Forms
  var RTL_RE = /[\u0590-\u05FF\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB1D-\uFB4F\uFE70-\uFEFF]/;
  // First-strong: matches either RTL or LTR letter
  var STRONG_LTR_RE = /[A-Za-z\u00C0-\u024F]/;

  // Tight selector for code containers (NOT the broad [class*='code'] from the mac version)
  var CODE_SELECTOR = "pre, code, kbd, samp, .cm-editor, .cm-content, .cm-line";

  // Block-level text containers we want to direction-flip
  var BLOCK_SELECTOR = "p, li, blockquote, td, th, h1, h2, h3, h4, h5, h6, figcaption, dd, dt";

  // Editable inputs we follow per-keystroke
  var INPUT_SELECTOR = "textarea, [contenteditable='true'], [role='textbox']";

  function hasRTL(text) {
    return RTL_RE.test(text || "");
  }

  function firstStrongDirection(text) {
    text = text || "";
    for (var i = 0; i < text.length; i++) {
      var ch = text.charCodeAt(i);
      // RTL ranges
      if ((ch >= 0x0590 && ch <= 0x05FF) ||
          (ch >= 0x0600 && ch <= 0x06FF) ||
          (ch >= 0x0750 && ch <= 0x077F) ||
          (ch >= 0x08A0 && ch <= 0x08FF) ||
          (ch >= 0xFB1D && ch <= 0xFB4F) ||
          (ch >= 0xFE70 && ch <= 0xFEFF)) return "rtl";
      // LTR letters
      if (STRONG_LTR_RE.test(text[i])) return "ltr";
    }
    return null;
  }

  function setDir(el, dir) {
    if (!el || !dir) return;
    if (el.getAttribute("dir") === dir) return; // skip redundant writes
    el.setAttribute("dir", dir);
  }

  // Use textContent (cheap, no reflow) instead of innerText (forces layout).
  // Only read .value on form fields — on <li>/<option> it's a number, not text.
  function getText(el) {
    var tag = el.tagName;
    if (tag === "TEXTAREA" || tag === "INPUT") {
      return el.value || "";
    }
    return el.textContent || "";
  }

  function processBlock(el) {
    // Skip if inside a code container
    if (el.closest(CODE_SELECTOR)) return;

    var text = getText(el);
    if (!text) return;
    if (!hasRTL(text)) return;

    setDir(el, "rtl");

    // Walk up to the nearest list and flip it too, so bullets/numbers move to the right
    var list = el.closest("ul, ol");
    if (list && list.getAttribute("dir") !== "rtl") {
      list.setAttribute("dir", "rtl");
    }
  }

  function processInput(el) {
    var text = getText(el);
    var dir = firstStrongDirection(text);
    if (dir) setDir(el, dir);
  }

  // Process a single node and its relevant descendants
  function processSubtree(root) {
    if (!root || root.nodeType !== 1 || !root.querySelectorAll) return;

    // If the root itself is a block, process it
    if (root.matches && root.matches(BLOCK_SELECTOR)) {
      processBlock(root);
    } else if (root.matches && root.matches(INPUT_SELECTOR)) {
      processInput(root);
    }

    // Process descendants — but only the relevant ones
    var blocks = root.querySelectorAll(BLOCK_SELECTOR);
    for (var i = 0; i < blocks.length; i++) processBlock(blocks[i]);

    var inputs = root.querySelectorAll(INPUT_SELECTOR);
    for (var j = 0; j < inputs.length; j++) processInput(inputs[j]);
  }

  function injectStyles() {
    if (document.getElementById("claude-rtl-hebrew-style")) return;
    if (!document.head) return;

    var style = document.createElement("style");
    style.id = "claude-rtl-hebrew-style";
    // Scope everything to [dir="rtl"] to avoid affecting English-only content
    style.textContent =
      '[dir="rtl"] {' +
      '  direction: rtl;' +
      '  text-align: right;' +
      '  unicode-bidi: plaintext;' +
      '}' +
      '[dir="rtl"] pre,' +
      '[dir="rtl"] code,' +
      '[dir="rtl"] kbd,' +
      '[dir="rtl"] samp,' +
      '[dir="rtl"] .cm-editor,' +
      '[dir="rtl"] .cm-content {' +
      '  direction: ltr;' +
      '  text-align: left;' +
      '  unicode-bidi: embed;' +
      '}' +
      // Inline code inside RTL paragraph should flow with the paragraph
      '[dir="rtl"] :not(pre) > code {' +
      '  unicode-bidi: isolate;' +
      '}';
    document.head.appendChild(style);
  }

  function initialScan() {
    injectStyles();
    if (document.body) processSubtree(document.body);
  }

  function attachObservers() {
    // Per-keystroke direction switching in inputs
    document.addEventListener("input", function (e) {
      var el = e.target;
      if (!el || !el.matches) return;
      if (!el.matches(INPUT_SELECTOR)) return;
      processInput(el);
    }, true);

    // Process only the changed subtrees, not the whole document
    var pendingNodes = new Set();
    var rafScheduled = false;

    function flush() {
      rafScheduled = false;
      pendingNodes.forEach(function (node) {
        if (node.isConnected) processSubtree(node);
      });
      pendingNodes.clear();
    }

    var observer = new MutationObserver(function (mutations) {
      for (var i = 0; i < mutations.length; i++) {
        var m = mutations[i];
        if (m.type === "childList") {
          for (var j = 0; j < m.addedNodes.length; j++) {
            var n = m.addedNodes[j];
            if (n.nodeType === 1) pendingNodes.add(n);
          }
        } else if (m.type === "characterData") {
          // text content changed — re-evaluate the parent block
          var parent = m.target.parentNode;
          while (parent && parent.nodeType === 1) {
            if (parent.matches && parent.matches(BLOCK_SELECTOR)) {
              pendingNodes.add(parent);
              break;
            }
            parent = parent.parentNode;
          }
        }
      }
      if (!rafScheduled && pendingNodes.size > 0) {
        rafScheduled = true;
        requestAnimationFrame(flush);
      }
    });

    function startObserving() {
      if (!document.body) return false;
      observer.observe(document.body, {
        childList: true,
        subtree: true,
        characterData: true
      });
      return true;
    }

    if (!startObserving()) {
      // body not ready yet — wait
      var bodyWaiter = new MutationObserver(function () {
        if (startObserving()) bodyWaiter.disconnect();
      });
      bodyWaiter.observe(document.documentElement, { childList: true });
    }
  }

  function init() {
    initialScan();
    attachObservers();
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init, { once: true });
  } else {
    init();
  }
})();
// CLAUDE_RTL_HEBREW_PATCH_END
