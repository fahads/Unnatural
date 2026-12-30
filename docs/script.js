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
  var hint = document.getElementById("demoHint");
  var upBtn = document.getElementById("scrollUpBtn");
  var downBtn = document.getElementById("scrollDownBtn");
  if (!toggle || !pane) return;

  var natural = false; // start on the browser's baseline: traditional
  var reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  var STEP = 220;

  function render() {
    toggle.setAttribute("aria-pressed", String(natural));
    toggle.setAttribute("aria-label", natural
      ? "Toggle scrolling mode. Currently natural, trackpad icon."
      : "Toggle scrolling mode. Currently traditional, mouse icon.");
    label.textContent = natural ? "Trackpad" : "Mouse";
    iconMouse.hidden = natural;
    iconPad.hidden = !natural;
    badge.classList.toggle("is-natural", natural);
    badgeText.textContent = natural ? "Natural scrolling" : "Traditional scrolling";
    hint.textContent = natural
      ? "Natural now: scroll down to move up the page — and vice versa."
      : "Traditional now: scroll down to move down the page.";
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

  // Wheel: only inside the demo pane (overscroll-behavior: contain keeps
  // page scrolling outside it). In natural mode we invert the baseline.
  pane.addEventListener("wheel", function (e) {
    e.preventDefault();
    pane.scrollTop += natural ? -e.deltaY : e.deltaY;
  }, { passive: false });

  function nudge(down) {
    // Buttons simulate a wheel gesture, so they follow the current mode:
    // "Scroll down" in natural mode moves the page up.
    var delta = (natural ? -1 : 1) * (down ? STEP : -STEP);
    pane.scrollBy({ top: delta, behavior: reduced ? "auto" : "smooth" });
    pane.focus({ preventScroll: true });
  }
  upBtn.addEventListener("click", function () { nudge(false); });
  downBtn.addEventListener("click", function () { nudge(true); });

  pane.addEventListener("keydown", function (e) {
    var page = pane.clientHeight * 0.8;
    if (e.key === "ArrowDown") { e.preventDefault(); nudge(true); }
    else if (e.key === "ArrowUp") { e.preventDefault(); nudge(false); }
    else if (e.key === "PageDown") { e.preventDefault(); pane.scrollBy({ top: (natural ? -page : page), behavior: reduced ? "auto" : "smooth" }); }
    else if (e.key === "PageUp") { e.preventDefault(); pane.scrollBy({ top: (natural ? page : -page), behavior: reduced ? "auto" : "smooth" }); }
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
})();
