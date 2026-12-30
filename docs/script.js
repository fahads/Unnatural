/* Unnatural demo — simulation only. Never touches OS preferences. */
(function () {
  "use strict";
  var toggle = document.getElementById("demoToggle");
  var pane = document.getElementById("demoScroll");
  var badge = document.getElementById("modeBadge");
  var badgeText = document.getElementById("modeBadgeText");
  var label = document.getElementById("toggleLabel");
  var iconMouse = document.getElementById("toggleIconMouse");
  var iconPad = document.getElementById("toggleIconPad");
  var upBtn = document.getElementById("scrollUpBtn");
  var downBtn = document.getElementById("scrollDownBtn");
  if (!toggle || !pane) return;

  var natural = false; // start on the browser's baseline: traditional
  var reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  var STEP = 220;

  function setIcon(el, visible) {
    // Explicit attribute toggling (works reliably for inline SVG).
    if (visible) { el.removeAttribute("hidden"); }
    else { el.setAttribute("hidden", ""); }
  }

  function render() {
    toggle.setAttribute("aria-pressed", String(natural));
    toggle.setAttribute("aria-label", natural
      ? "Toggle scrolling mode. Currently natural, trackpad icon."
      : "Toggle scrolling mode. Currently traditional, mouse icon.");
    label.textContent = natural ? "Trackpad" : "Mouse";
    setIcon(iconMouse, !natural);
    setIcon(iconPad, natural);
    badge.classList.toggle("is-natural", natural);
    badgeText.textContent = natural ? "Natural scrolling" : "Traditional scrolling";
  }

  toggle.addEventListener("click", function () {
    natural = !natural;
    render();
    if (!reduced) {
      pane.animate(
        [{ transform: "translateY(0)" }, { transform: natural ? "translateY(-5px)" : "translateY(5px)" }, { transform: "translateY(0)" }],
        { duration: 240, easing: "ease-out" }
      );
    }
  });

  // Wheel: invert in natural mode, but only intercept while the pane can
  // still move in the requested simulated direction. At a boundary, leave
  // the event alone so the visitor scrolls the outer page. Ignore zoom
  // (Ctrl/Cmd), horizontal gestures, and unrelated input.
  pane.addEventListener("wheel", function (e) {
    if (e.ctrlKey || e.metaKey) return;
    if (Math.abs(e.deltaX) > Math.abs(e.deltaY)) return;
    var delta = e.deltaY;
    if (e.deltaMode === 1) delta *= 16;
    else if (e.deltaMode === 2) delta *= pane.clientHeight;
    if (delta === 0) return;
    var effective = natural ? -delta : delta;
    var max = pane.scrollHeight - pane.clientHeight;
    if (max <= 0) return;
    if (effective > 0 && pane.scrollTop >= max - 1) return;
    if (effective < 0 && pane.scrollTop <= 0) return;
    e.preventDefault();
    pane.scrollTop += effective;
  }, { passive: false });

  // Scroll buttons move the document visually, in either mode.
  function nudge(down) {
    pane.scrollBy({ top: down ? STEP : -STEP, behavior: reduced ? "auto" : "smooth" });
    pane.focus({ preventScroll: true });
  }
  upBtn.addEventListener("click", function () { nudge(false); });
  downBtn.addEventListener("click", function () { nudge(true); });

  // Keyboard arrows / Page keys act as simulated wheel gestures, so they
  // invert in natural mode. Home / End are absolute positions.
  pane.addEventListener("keydown", function (e) {
    var page = pane.clientHeight * 0.8;
    function by(d) {
      e.preventDefault();
      pane.scrollBy({ top: natural ? -d : d, behavior: reduced ? "auto" : "smooth" });
    }
    if (e.key === "ArrowDown") by(STEP);
    else if (e.key === "ArrowUp") by(-STEP);
    else if (e.key === "PageDown") by(page);
    else if (e.key === "PageUp") by(-page);
    else if (e.key === "Home") { e.preventDefault(); pane.scrollTo({ top: 0, behavior: reduced ? "auto" : "smooth" }); }
    else if (e.key === "End") { e.preventDefault(); pane.scrollTo({ top: pane.scrollHeight, behavior: reduced ? "auto" : "smooth" }); }
  });

  // Cosmetic menu-bar clock.
  var clock = document.getElementById("demoClock");
  if (clock) {
    function tick() {
      var d = new Date();
      var h = d.getHours() % 12 || 12;
      clock.textContent = h + ":" + String(d.getMinutes()).padStart(2, "0");
    }
    tick();
    setInterval(tick, 30000);
  }

  render();

  // Start partway through the document so either direction works at once.
  requestAnimationFrame(function () {
    var max = pane.scrollHeight - pane.clientHeight;
    if (max > 0) pane.scrollTop = Math.round(max * 0.35);
  });
})();
