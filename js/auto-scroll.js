// Gentle auto-scroll: once the invitation is open, if the guest hasn't
// scrolled or touched the page for IDLE_MS, slowly scroll down. Any wheel,
// touch, click or key press stops it and restarts the idle timer.
(function () {
  var IDLE_MS = 5000;
  var SPEED = 45; // pixels per second

  if (window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;

  var lastInput = 0;     // time of the last user interaction (0 = page not open yet)
  var scrolling = false; // true while we are auto-scrolling
  var carry = 0;         // fractional pixels not yet scrolled
  var lastFrame = 0;

  function contentReady() {
    return !!document.querySelector("main");
  }

  function userActed() {
    lastInput = performance.now();
    scrolling = false;
    carry = 0;
  }

  ["wheel", "touchstart", "touchmove", "pointerdown", "keydown"].forEach(function (type) {
    window.addEventListener(type, userActed, { passive: true, capture: true });
  });

  // A scroll we did not cause (scrollbar drag, find-in-page, anchor jump) also counts.
  // (While we are scrolling, scroll events are our own, so ignore them.)
  window.addEventListener("scroll", function () {
    if (lastInput && !scrolling) lastInput = performance.now();
  }, { passive: true });

  function blocked() {
    var el = document.activeElement;
    if (el && /^(INPUT|TEXTAREA|SELECT)$/.test(el.tagName)) return true; // filling the RSVP form
    if (el && el.isContentEditable) return true;
    if (document.body.hasAttribute("data-scroll-locked")) return true;    // a dialog is open
    if (getComputedStyle(document.body).overflow === "hidden") return true;
    return false;
  }

  function atBottom() {
    var doc = document.documentElement;
    return window.scrollY + window.innerHeight >= doc.scrollHeight - 2;
  }

  function tick(now) {
    var dt = lastFrame ? Math.min(now - lastFrame, 100) : 0;
    lastFrame = now;

    if (!lastInput) {
      if (contentReady()) lastInput = now; // start the 5s countdown once the intro is gone
    } else if (!scrolling) {
      if (now - lastInput >= IDLE_MS && !blocked() && !atBottom()) scrolling = true;
    } else if (blocked() || atBottom()) {
      scrolling = false;
      carry = 0;
    } else {
      carry += (SPEED * dt) / 1000;
      var step = Math.floor(carry);
      if (step > 0) {
        carry -= step;
        window.scrollBy({ top: step, left: 0, behavior: "instant" });
      }
    }
    requestAnimationFrame(tick);
  }

  requestAnimationFrame(tick);
})();
