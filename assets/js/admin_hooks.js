// SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
//
// SPDX-License-Identifier: Apache-2.0

// THE HOOKS THE CORE'S OWN ADMIN TEMPLATES MOUNT, beside the code box (`pb_code_editor.js`) and the
// rich-text editor (`pb_content_editor.js`): the dashboard's widget grid and its library tray, the
// parts of a content component in its settings drawer, the media thumbnails, a widget's bounded
// number fields, the sidebar's scroll position, the preview modal's frame, a countdown, and a wide
// drawing's pan and zoom box (`PanZoom`, which an extension's page may mount too); `index.js` hands
// all eleven to the host's admin bundle.
//
// `sortablejs` is a peer dependency (package.json): it comes from the host's own
// `assets/node_modules`, which the host's esbuild profile puts on `NODE_PATH`.

import Sortable from "sortablejs";

// A THUMBNAIL WHOSE IMAGE MAY NEVER ARRIVE — the media gallery's cards, the Assets sheet's rows, the
// media table's preview cell. Every one of them paints a type glyph BEHIND the <img>, so a file that
// no longer exists on disk only has to get the image out of the way for the glyph to be what you
// see. A loaded image gets a background of its own where the element asks for one, or a transparent
// PNG picks up the tile's tint instead of sitting on paper.
//
// It exists because `onload=`/`onerror=` cannot: an enforced CSP blocks inline event handlers
// outright, and there is no nonce or hash that applies to them — the attribute is the violation.
// A listener bound from the admin bundle is ordinary same-origin script, which the policy allows.
//
// THE `complete` CHECK IS THE PART THE ATTRIBUTES DID NOT NEED. They were parsed before the request
// started, so no event could be missed. A hook mounts after the element is in the document, and a
// cached image is already finished by then — it will never fire `load` again, and without this every
// second visit to the page would show the glyph under an image that is perfectly fine.
const MediaThumb = {
  mounted() {
    this.sync();
  },
  updated() {
    this.sync();
  },
  sync() {
    const img = this.el.querySelector("img");
    if (!img) return;

    if (img !== this.img) {
      this.detach();
      this.img = img;
      this.settled = (event) => this.settle(event.type === "load");
      img.addEventListener("load", this.settled);
      img.addEventListener("error", this.settled);
    }

    // A patch may have swapped the src for another record's, so the verdict on the old one is
    // cleared before the new one is judged.
    img.style.display = "";
    img.style.background = "";
    if (img.complete) this.settle(img.naturalWidth > 0);
  },
  settle(loaded) {
    if (!loaded) {
      this.img.style.display = "none";
      return;
    }

    const background = this.el.dataset.loadedBackground;
    if (background) this.img.style.background = background;
  },
  detach() {
    if (!this.img) return;
    this.img.removeEventListener("load", this.settled);
    this.img.removeEventListener("error", this.settled);
    this.img = null;
  },
  destroyed() {
    this.detach();
  },
};

// Admin dashboard widget grid: drag-to-reorder within the grid, and a shared Sortable group with
// the widget library tray so chips drop in ("add_at") and widgets drag off the board ("hide" via
// the tray's onAdd). Dragging is enabled only while data-customize="true". Touch-friendly: the
// short delayOnTouchOnly hold starts a drag while taps and page scroll keep working.
const DashboardGrid = {
  mounted() {
    this.sorter = new Sortable(this.el, {
      group: "dash-widgets",
      animation: 150,
      handle: "[data-drag-handle]",
      draggable: "[data-id]",
      delay: 120,
      delayOnTouchOnly: true,
      forceFallback: true,
      fallbackTolerance: 5,
      ghostClass: "opacity-40",
      dragClass: "shadow-2xl",
      disabled: this.el.dataset.customize !== "true",
      onAdd: (evt) => {
        const id = evt.item.dataset.id;
        const index = evt.newIndex;
        evt.item.remove();
        this.pushEvent("add_at", { id, index });
      },
      onEnd: (evt) => {
        if (evt.from !== evt.to || evt.oldIndex === evt.newIndex) return;
        const ids = Array.from(
          this.el.querySelectorAll(":scope > [data-id]"),
        ).map((el) => el.dataset.id);
        this.pushEvent("reorder", { ids });
      },
    });
  },
  updated() {
    this.sorter?.option("disabled", this.el.dataset.customize !== "true");
  },
  destroyed() {
    this.sorter?.destroy();
  },
};

// The widget library tray: chips drag onto the grid (handled by the grid's onAdd); a widget card
// dropped HERE is removed from the board ("hide"). Chips also add on plain click/tap.
const DashboardTray = {
  mounted() {
    this.sorter = new Sortable(this.el, {
      // A card the page always shows (`data-always`) is moved about the board and not off it.
      group: {
        name: "dash-widgets",
        put: (_to, _from, item) => !item.hasAttribute("data-always"),
      },
      sort: false,
      animation: 150,
      draggable: "[data-id]",
      delay: 120,
      delayOnTouchOnly: true,
      forceFallback: true,
      fallbackTolerance: 5,
      ghostClass: "opacity-40",
      dragClass: "shadow-2xl",
      onAdd: (evt) => {
        const id = evt.item.dataset.id;
        evt.item.remove();
        this.pushEvent("hide", { id });
      },
    });
  },
  destroyed() {
    this.sorter?.destroy();
  },
};

// THE PARTS ONE COMPONENT HOLDS in the content editor's settings drawer, dragged by their grips to
// another place among themselves. Sortable moves the part in the page; it is put back where it was
// and the server is told which part it was dropped beside (`part_move`, `to`), whose answer draws
// the new order — the parts' ids name their places, and the page must not hold an order the
// server did not draw.
const ContentParts = {
  mounted() {
    this.sorter = new Sortable(this.el, {
      animation: 150,
      handle: "[data-part='grip']",
      draggable: "[data-content-part]",
      forceFallback: true,
      fallbackTolerance: 5,
      ghostClass: "opacity-40",
      onStart: (evt) => {
        this.home = evt.item.nextSibling;
      },
      onEnd: (evt) => {
        const { item, oldDraggableIndex: from, newDraggableIndex: to } = evt;
        if (from === to) return;

        const parts = this.parts();
        const beside = parts[to < from ? to + 1 : to - 1];

        this.el.insertBefore(item, this.home);
        if (!beside) return;

        this.pushEventTo(this.el.dataset.target, "part_move", {
          path: item.dataset.contentPart,
          to: beside.dataset.contentPart,
        });
      },
    });
  },
  parts() {
    return Array.from(this.el.children).filter((el) => el.matches("[data-content-part]"));
  },
  destroyed() {
    this.sorter?.destroy();
  },
};

// A number field the server bounds, bounded on the client too. The gear panel it lives in is
// `phx-update="ignore"`, so once rendered its inputs are never patched again: a value the server
// clamps is stored clamped while the field keeps showing what was typed, for the rest of the
// session. Snapping on blur rather than on every keystroke leaves typing alone.
const NumberBounds = {
  mounted() {
    // `getAttribute`, not `el.min`: an absent bound reads as "" there and `Number("")` is 0, which
    // would hold every unbounded field to zero.
    const bound = (name) => {
      const raw = this.el.getAttribute(name);

      return raw === null || raw === "" ? null : Number(raw);
    };

    this.onBlur = () => {
      const value = Number(this.el.value);

      if (this.el.value === "" || Number.isNaN(value)) return;

      const min = bound("min");
      const max = bound("max");

      let bounded = value;

      if (min !== null && !Number.isNaN(min)) bounded = Math.max(min, bounded);
      if (max !== null && !Number.isNaN(max)) bounded = Math.min(max, bounded);

      if (bounded !== value) {
        this.el.value = String(bounded);
        this.el.dispatchEvent(new Event("input", { bubbles: true }));
      }
    };

    this.el.addEventListener("blur", this.onBlur);
  },
  destroyed() {
    this.el.removeEventListener("blur", this.onBlur);
  },
};

// The admin sidebar's scrolling nav. It is drawn by the LiveView layout, so every live navigation
// replaces it with a fresh element at the top; this puts it back where the reader left it. The
// position lives in `sessionStorage`, one per tab, so it also survives the full page loads into and
// out of the builder. Then the active link is scrolled into view, which moves nothing when it is
// already in view.
//
// It also keeps what the reader folded. A group or a branch folds with `Phoenix.LiveView.JS`, but
// `JS` cannot write storage, so the hook remembers each fold in `localStorage` (one map of panel id
// to open, for every tab and the next visit) and puts it back on the fresh nav. Only a menu section
// (Runtime, Account, Plugins) is remembered: a branch under an entry (`sbi-...`) is closed on every
// load unless it holds the open page, and opens only when the admin clicks it. A panel that holds
// the open page stays open whatever was remembered. The fold is put back through `this.js()`, so a
// later patch of the sidebar keeps it, as it keeps one made by a click.
const SIDEBAR_SCROLL_KEY = "admin-sidebar:scrollTop";
const SIDEBAR_FOLDS_KEY = "admin-sidebar:folds";

// A branch under an entry is never remembered; only a section of the menu is.
function remembered(id) {
  return !id.startsWith("sbi-");
}

function readFolds() {
  try {
    const folds = JSON.parse(localStorage.getItem(SIDEBAR_FOLDS_KEY));

    return folds && typeof folds === "object" && !Array.isArray(folds) ? folds : {};
  } catch (_denied) {
    // Refused storage or a value that is not JSON: nothing is remembered.
    return {};
  }
}

// LiveView runs the fold from its own click listener on `window`, after this one, so the state the
// click leads to is the opposite of the one read here.
function rememberFold(event) {
  const button = event.target.closest?.("[data-fold]");
  const id = button?.getAttribute("aria-controls");

  if (!id || !remembered(id)) return;

  const folds = readFolds();
  folds[id] = button.getAttribute("aria-expanded") !== "true";

  try {
    localStorage.setItem(SIDEBAR_FOLDS_KEY, JSON.stringify(folds));
  } catch (_denied) {
    // Without storage the fold lasts until the panel is drawn again.
  }
}

// Puts each remembered fold under `el` back, through the hook's `js` so a later patch keeps it. A
// panel holding the open page stays open.
function restoreFolds(el, js) {
  const folds = readFolds();

  el.querySelectorAll("[data-fold]").forEach((button) => {
    const id = button.getAttribute("aria-controls");
    const panel = id && document.getElementById(id);

    if (!panel || !remembered(id) || typeof folds[id] !== "boolean") return;

    const open = folds[id] || panel.querySelector("[aria-current='page']") !== null;

    js.setAttribute(button, "aria-expanded", String(open));

    if (open) {
      js.removeClass(panel, "hidden");
    } else {
      js.addClass(panel, "hidden");
    }
  });
}

// A link hidden by its own list (or by the wide or narrow half of the nav) has no box to scroll to.
function shown(el) {
  return typeof el.checkVisibility !== "function" || el.checkVisibility();
}

const SidebarScroll = {
  mounted() {
    let saved = null;

    try {
      saved = sessionStorage.getItem(SIDEBAR_SCROLL_KEY);
    } catch (_denied) {
      // Private browsing may refuse sessionStorage; fall back to the active link below.
    }

    restoreFolds(this.el, this.js());

    const top = saved === null ? NaN : parseInt(saved, 10);

    if (!Number.isNaN(top)) this.el.scrollTop = top;

    [...this.el.querySelectorAll("[aria-current='page']")]
      .find(shown)
      ?.scrollIntoView({ block: "nearest" });

    this.frame = null;
    this.onScroll = () => {
      if (this.frame !== null) return;

      this.frame = requestAnimationFrame(() => {
        this.frame = null;

        // A nav already swapped out reads 0; keep the position the reader actually left.
        if (!this.el.isConnected) return;

        try {
          sessionStorage.setItem(SIDEBAR_SCROLL_KEY, String(this.el.scrollTop));
        } catch (_denied) {
          // Without storage the position is simply not kept.
        }
      });
    };

    this.el.addEventListener("scroll", this.onScroll, { passive: true });
    this.el.addEventListener("click", rememberFold);
  },
  destroyed() {
    this.el.removeEventListener("scroll", this.onScroll);
    this.el.removeEventListener("click", rememberFold);

    if (this.frame !== null) cancelAnimationFrame(this.frame);
  },
};

// The bell's "What needs you" groups (`MishkaCmsCore.Layouts.TopbarNeeds`): a group folds with
// `Phoenix.LiveView.JS`, and this keeps the fold as `SidebarScroll` keeps the sidebar's, in the same
// `localStorage` map, so a group folded on one page stays folded on the next and on the next visit.
const RememberFolds = {
  mounted() {
    restoreFolds(this.el, this.js());
    this.el.addEventListener("click", rememberFold);
  },
  destroyed() {
    this.el.removeEventListener("click", rememberFold);
  },
};

// THE PREVIEW MODAL'S FRAME, whose "Loading the preview…" note sits behind the iframe. A page with
// no background of its own let the note show through it after the page had loaded, so the note goes
// on the frame's `load`. A hook because nothing else can: `Phoenix.LiveView.JS` binds no `load`,
// and the CSP refuses an inline `onload`. The frame and the note are re-keyed together for every new
// address, so a new frame brings its note back; a patch that keeps the frame keeps the note hidden.
const PreviewFrame = {
  mounted() {
    this.sync();
  },
  updated() {
    this.sync();
  },
  sync() {
    const frame = this.el.querySelector("iframe");
    if (!frame) return;

    if (frame !== this.frame) {
      this.frame = frame;
      this.loaded = false;
      frame.addEventListener("load", () => {
        if (this.frame !== frame) return;
        this.loaded = true;
        this.hide();
      });
    }

    if (this.loaded) this.hide();
  },
  hide() {
    const spinner = this.el.querySelector("[data-preview-spinner]");
    if (spinner) spinner.hidden = true;
  },
};

// THE BROWSER'S TIME ZONE on the click of a button: its `phx-click` carries `time_zone`, the IANA name,
// so a form it opens can start with it ("Add Site"). A hook because only a script can ask the
// browser, and `Phoenix.LiveView.JS` cannot. Nothing is sent before the click. A patch takes the
// attribute off again, so it is put back.
const BrowserZone = {
  mounted() {
    this.tell();
  },
  updated() {
    this.tell();
  },
  tell() {
    const zone = Intl.DateTimeFormat().resolvedOptions().timeZone;
    if (zone) this.el.setAttribute("phx-value-time_zone", zone);
  },
};

// A COUNTDOWN TO AN END TIME THE SERVER SENT ONCE: a card's expiry, a run's time limit. A hook
// because `Phoenix.LiveView.JS` cannot tick, and a server that sent a new number every second would
// cost a message per second per open page. The element is `<time datetime="<ISO end>">`, drawn by
// `MishkaCmsCoreWeb.Live.Admin.LivePage.countdown/1` with the first words already in it and
// `phx-update="ignore"`, so the server never writes over the ticking text. `data-done` is what it
// says once the end has passed. A new `datetime` (the server moved the end) is read on `updated`.
// `data-warn` is a number of seconds: while less time than that is left the element carries
// `data-warning`, so its `data-warning:` classes (amber, say) turn on as it ticks. It is set again on
// every tick and on `updated`, since a server patch drops a `data-*` attribute it did not render.
//
// The words are the page's when it gives them, so a translated page ticks in its own language:
// `data-days`, `data-hours`, `data-minutes` and `data-seconds` are templates (`"%{h} h %{m} min"`)
// with `%{d}`, `%{h}`, `%{m}` and `%{s}` where the numbers go, and `%{hh}`, `%{mm}`, `%{ss}` for
// two digits. The biggest unit with words that fits the time left is used, else the smallest one
// with words, and it counts all the time above it: with no `data-days`, two days read "50 h 3 min".
// With none of the four the English words: "2d 3h", "2h 14m", "3m 05s", "45s". `data-text` is the
// sentence the time sits in, `%{time}` where it goes, so only the time changes and the page's word
// order stays. `data-within` is a number of seconds: while more than that is left the hook leaves
// the server's first words as they are (a "3 days" no template can say), and ticks once under it.
const COUNTDOWN_WORDS = {
  days: "%{d}d %{h}h",
  hours: "%{h}h %{m}m",
  minutes: "%{m}m %{ss}s",
  seconds: "%{s}s",
};

const COUNTDOWN_UNITS = [
  ["days", 86400, "d"],
  ["hours", 3600, "h"],
  ["minutes", 60, "m"],
  ["seconds", 1, "s"],
];

export function countdownText(ms, words = COUNTDOWN_WORDS) {
  const total = Math.max(0, Math.floor(ms / 1000));
  const given = COUNTDOWN_UNITS.filter(([unit]) => words[unit]);

  if (given.length === 0) return countdownText(ms);

  const [unit, size, key] = given.find(([, size]) => total >= size) ?? given[given.length - 1];
  const values = {
    d: Math.floor(total / 86400),
    h: Math.floor((total % 86400) / 3600),
    m: Math.floor((total % 3600) / 60),
    s: total % 60,
  };
  values[key] = Math.floor(total / size);
  values.hh = String(values.h).padStart(2, "0");
  values.mm = String(values.m).padStart(2, "0");
  values.ss = String(values.s).padStart(2, "0");

  return words[unit].replace(/%\{(\w+)\}/g, (match, name) =>
    name in values ? String(values[name]) : match,
  );
}

function countdownWords(dataset) {
  const words = {
    days: dataset.days,
    hours: dataset.hours,
    minutes: dataset.minutes,
    seconds: dataset.seconds,
  };

  return Object.values(words).some(Boolean) ? words : COUNTDOWN_WORDS;
}

const Countdown = {
  mounted() {
    this.tick();
    this.timer = setInterval(() => this.tick(), 1000);
  },
  updated() {
    this.tick();
  },
  destroyed() {
    clearInterval(this.timer);
  },
  tick() {
    const left = Date.parse(this.el.getAttribute("datetime")) - Date.now();

    if (Number.isNaN(left)) return;

    const { dataset } = this.el;
    const warn = Number.parseFloat(dataset.warn);
    this.el.toggleAttribute("data-warning", warn > 0 && left < warn * 1000);

    if (left <= 0) {
      this.el.textContent = dataset.done || this.say(countdownText(0, countdownWords(dataset)));
      clearInterval(this.timer);
      return;
    }

    const within = Number.parseFloat(dataset.within);
    if (within > 0 && left >= within * 1000) return;

    this.el.textContent = this.say(countdownText(left, countdownWords(dataset)));
  },
  say(time) {
    const text = this.el.dataset.text;
    return text ? text.replace("%{time}", () => time) : time;
  },
};

// A WIDE DRAWING SHOWN WHOLE IN A NARROW BOX, which the reader moves and zooms like a map: a page's
// diagram kept at its desktop size and shape inside a scrolling box on a narrow screen. The box scrolls by touch on its own (`touch-action: pan-x pan-y`); this hook adds what
// `Phoenix.LiveView.JS` cannot: it measures the box to fit the drawing to its width, reads a
// two-finger pinch, zooms it with Ctrl or Cmd and the wheel (a trackpad pinch reaches a page as a
// wheel with `ctrlKey`), and drags it with a mouse.
//
//   * `data-zoom-width` is the drawing's own width in px: the hook keeps `--pz-fit` (the box's width
//     over it, at most 1) on the box and sends it to the page, `{fit: n}`, when it changes.
//   * A pinch sets `--pz-pinch` and `data-pinching` while the fingers move, the page's CSS drawing
//     at that zoom, keeps the point between the fingers in place, and sends `{zoom: n}` when they
//     lift, between `data-zoom-min` (else the fit) and `data-zoom-max` (else 2). On the lift it
//     writes `--pz-zoom: n` on the drawing (the box's first child), the zoom the page answers with,
//     so the map does not jump back while the answer is on its way.
//   * Ctrl or Cmd with the wheel zooms the same way, toward the pointer: the zoom goes live while the
//     wheel turns and is sent once it has been still for 150ms. The listener is `passive: false`
//     because it must stop the browser's page zoom, and only while the pointer is over the box; a
//     wheel without the key scrolls the box as it always did. `Phoenix.LiveView.JS` cannot read
//     a wheel's key or delta, nor move the scroll to keep the point under the pointer.
//   * A drag of more than 4px with a mouse or a pen scrolls the box and swallows the click it ends with, so a drag
//     that ends on a box does not open it; the drag of a link or an image is not started.
//
// A page marks the box `data-zoom-fit="true"` while it shows the drawing fitted; the box goes back to
// its top left corner when it turns fitted, so a Fit never leaves the drawing's head scrolled out.
//
// Only a box that scrolls (its CSS `overflow` is not `visible`) pinches or drags: the same page
// wider than its breakpoint keeps the drawing as it is. The page names the event in
// `data-zoom-event` and keeps the zoom it answers in its own markup; it marks `style` and
// `data-pinching` as the hook's (`JS.ignore_attributes/1`), so a patch keeps them.
const PanZoom = {
  mounted() {
    const el = this.el;
    const pointers = new Map();
    let pinch = null;
    let drag = null;
    let swallow = false;
    let wheel = null;

    const send = (payload) => el.dataset.zoomEvent && this.pushEvent(el.dataset.zoomEvent, payload);
    const fitNow = () => Math.min(1, el.clientWidth / (Number(el.dataset.zoomWidth) || el.clientWidth));
    const zoomNow = () => Number(getComputedStyle(el.firstElementChild || el).zoom) || 1;
    const scrolls = () => !["", "visible"].includes(getComputedStyle(el).overflow);

    this.measure = () => {
      const fit = Math.round(fitNow() * 1000) / 1000;

      if (fit === this.fit) return;
      this.fit = fit;
      el.style.setProperty("--pz-fit", String(fit));
      send({ fit });
    };

    const clamp = (zoom) => {
      const min = Number(el.dataset.zoomMin) || this.fit || fitNow();
      const max = Number(el.dataset.zoomMax) || 2;

      return Math.min(max, Math.max(min, zoom));
    };

    // Draws the drawing at `to` while the zoom moves, and scrolls so the point at `x`, `y` (the
    // viewport's) keeps its place under the fingers or the pointer.
    const zoomAt = (from, to, x, y) => {
      const box = el.getBoundingClientRect();
      const left = x - box.left;
      const top = y - box.top;
      const ratio = to / from;

      el.dataset.pinching = "true";
      el.style.setProperty("--pz-pinch", String(to));
      el.scrollLeft = (el.scrollLeft + left) * ratio - left;
      el.scrollTop = (el.scrollTop + top) * ratio - top;
    };

    const settle = (zoom) => {
      zoom = Math.round(zoom * 1000) / 1000;
      el.firstElementChild?.style.setProperty("--pz-zoom", String(zoom));
      delete el.dataset.pinching;
      send({ zoom });
    };

    const spread = () => {
      const [a, b] = [...pointers.values()];

      return { dist: Math.hypot(a.x - b.x, a.y - b.y), x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 };
    };

    this.down = (event) => {
      if (!scrolls()) return;

      if (event.pointerType !== "touch") {
        if (event.button === 0) drag = { x: event.clientX, y: event.clientY, moved: false };
        return;
      }

      pointers.set(event.pointerId, { x: event.clientX, y: event.clientY });

      if (pointers.size === 2) {
        const start = spread();
        pinch = { ...start, zoom: zoomNow(), now: zoomNow() };
      }
    };

    this.move = (event) => {
      if (drag) {
        const dx = event.clientX - drag.x;
        const dy = event.clientY - drag.y;

        if (!drag.moved && Math.hypot(dx, dy) <= 4) return;
        drag.moved = true;
        el.scrollLeft -= dx;
        el.scrollTop -= dy;
        drag.x = event.clientX;
        drag.y = event.clientY;
        return;
      }

      if (!pointers.has(event.pointerId)) return;
      pointers.set(event.pointerId, { x: event.clientX, y: event.clientY });
      if (!pinch || pointers.size !== 2) return;

      const now = spread();
      const zoom = clamp((pinch.zoom * now.dist) / (pinch.dist || 1));

      zoomAt(pinch.now, zoom, pinch.x, pinch.y);
      pinch.now = zoom;
    };

    this.up = (event) => {
      if (drag) {
        swallow = drag.moved;
        drag = null;
        return;
      }

      pointers.delete(event.pointerId);

      if (pinch && pointers.size < 2) {
        const zoom = pinch.now;

        pinch = null;
        settle(zoom);
      }
    };

    this.wheel = (event) => {
      if (!(event.ctrlKey || event.metaKey) || pinch || !scrolls()) return;

      event.preventDefault();

      const lines = [1, 16, 400][event.deltaMode] || 1;
      const delta = Math.max(-60, Math.min(60, event.deltaY * lines));
      const from = wheel?.now ?? zoomNow();
      const zoom = clamp(from * Math.exp(-delta * 0.006));

      wheel ??= { start: from, now: from };
      clearTimeout(this.wheelTimer);

      if (zoom !== from) {
        zoomAt(from, zoom, event.clientX, event.clientY);
        wheel.now = zoom;
      }

      this.wheelTimer = setTimeout(this.settleWheel, 150);
    };

    this.settleWheel = () => {
      const { start, now } = wheel;

      wheel = null;
      if (now === start) delete el.dataset.pinching;
      else settle(now);
    };

    this.nodrag = (event) => event.preventDefault();

    this.click = (event) => {
      if (!swallow) return;
      swallow = false;
      event.preventDefault();
      event.stopPropagation();
    };

    el.addEventListener("pointerdown", this.down);
    window.addEventListener("pointermove", this.move);
    window.addEventListener("pointerup", this.up);
    window.addEventListener("pointercancel", this.up);
    el.addEventListener("click", this.click, true);
    el.addEventListener("dragstart", this.nodrag);
    el.addEventListener("wheel", this.wheel, { passive: false });

    this.resize = typeof ResizeObserver === "undefined" ? null : new ResizeObserver(this.measure);
    this.resize?.observe(el);
    this.fitted = el.dataset.zoomFit === "true";
    this.measure();
  },
  updated() {
    const fitted = this.el.dataset.zoomFit === "true";

    if (fitted && !this.fitted) {
      this.el.scrollLeft = 0;
      this.el.scrollTop = 0;
    }

    this.fitted = fitted;
  },
  destroyed() {
    this.el.removeEventListener("pointerdown", this.down);
    window.removeEventListener("pointermove", this.move);
    window.removeEventListener("pointerup", this.up);
    window.removeEventListener("pointercancel", this.up);
    this.el.removeEventListener("click", this.click, true);
    this.el.removeEventListener("dragstart", this.nodrag);
    this.el.removeEventListener("wheel", this.wheel);
    clearTimeout(this.wheelTimer);
    this.resize?.disconnect();
  },
};

// COPY TO THE CLIPBOARD: `JS.dispatch("mishka:copy", detail: %{text: ...})` from any admin page
// (`MishkaCmsCoreWeb.Live.Admin.LivePage.copy/1`, which also asks the page for its toast). A
// listener and not a hook, because the button that copies needs no state of its own; the text is
// the event's `detail.text`, else the element's `data-copy`, else its own text.
export function copyText(event) {
  const el = event.target;
  const text = event.detail?.text ?? el?.dataset?.copy ?? el?.textContent ?? "";

  return navigator.clipboard?.writeText(text);
}

if (typeof window !== "undefined") window.addEventListener("mishka:copy", copyText);

// A LINK TO A #HASH WHOSE TARGET THE PAGE DRAWS LATER. LiveView scrolls to the address's hash one
// frame after a live navigation or a patch, and the browser once as a page loads, so a target drawn
// after an async read (the blocklist of Automation's Trust page, a ledger) is never reached and the
// page stays at the top. Once a page has loaded (`phx:page-loading-stop`), a hash whose target is
// not drawn yet is watched for until it appears, then scrolled to. The watch ends at the next
// navigation, when the reader scrolls or presses a key, or after `wait` milliseconds. A listener
// and not a hook, so every live link with a #hash, in any admin page, is covered with nothing on the
// link. Returns the function that ends the watch, or null when there is nothing to watch for.
const LATE_TARGET_STOPS = ["phx:page-loading-start", "wheel", "touchmove", "keydown"];

export function scrollToLateTarget(doc = document, wait = 10_000) {
  const win = doc.defaultView;
  const id = (win?.location.hash || "").slice(1);

  if (id === "" || doc.getElementById(id)) return null;

  let timer = null;

  const observer = new MutationObserver(() => {
    const target = doc.getElementById(id);

    if (target) {
      stop();
      target.scrollIntoView();
    }
  });

  function stop() {
    observer.disconnect();
    clearTimeout(timer);
    LATE_TARGET_STOPS.forEach((name) => win.removeEventListener(name, stop));
  }

  observer.observe(doc.body, { childList: true, subtree: true });
  LATE_TARGET_STOPS.forEach((name) => win.addEventListener(name, stop, { passive: true }));
  timer = setTimeout(stop, wait);

  return stop;
}

if (typeof window !== "undefined")
  window.addEventListener("phx:page-loading-stop", () => scrollToLateTarget());

export default {
  BrowserZone,
  Countdown,
  PanZoom,
  PreviewFrame,
  NumberBounds,
  SidebarScroll,
  RememberFolds,
  MediaThumb,
  DashboardGrid,
  DashboardTray,
  ContentParts,
};
