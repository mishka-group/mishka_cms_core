// SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
//
// SPDX-License-Identifier: Apache-2.0

import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";

import { countdownText, scrollToLateTarget } from "../js/admin_hooks.js";
import AdminHooks from "../js/index.js";

afterEach(() => {
  document.body.innerHTML = "";
});

// The gear panel this field lives in is `phx-update="ignore"`, so the server can never patch the
// value back. Whatever the field shows after the reader leaves it is what they keep seeing.
describe("NumberBounds", () => {
  function field(attrs) {
    document.body.innerHTML = `<input type="number" ${attrs} />`;

    const el = document.querySelector("input");
    const hook = Object.create(AdminHooks.NumberBounds);

    hook.el = el;
    hook.mounted();

    return el;
  }

  function blur(el, typed) {
    el.value = typed;
    el.dispatchEvent(new Event("blur"));

    return el.value;
  }

  test("snaps down to the maximum", () => {
    expect(blur(field('min="1" max="12"'), "999")).toBe("12");
  });

  test("snaps up to the minimum", () => {
    expect(blur(field('min="1" max="12"'), "0")).toBe("1");
  });

  test("leaves a value inside the bounds alone", () => {
    expect(blur(field('min="1" max="12"'), "7")).toBe("7");
  });

  test("leaves an empty field empty, which is not a zero", () => {
    expect(blur(field('min="1" max="12"'), "")).toBe("");
  });

  test("does nothing without bounds to hold it to", () => {
    expect(blur(field(""), "999")).toBe("999");
  });

  // The correction has to reach the server too, or the field and the stored value disagree the
  // other way round.
  test("announces the value it settled on", () => {
    const el = field('min="1" max="12"');
    const seen = [];

    el.addEventListener("input", () => seen.push(el.value));
    blur(el, "999");

    expect(seen).toEqual(["12"]);
  });
});

// The sidebar nav is replaced on every live navigation; the hook puts the new one where the reader
// left the old one, and with nothing remembered shows the page's own link.
describe("SidebarScroll", () => {
  const KEY = "admin-sidebar:scrollTop";
  let frames;
  let storage;

  // A `sessionStorage` stand-in that records writes, or refuses every call like a private window.
  function fakeStorage({ refuse = false } = {}) {
    const values = new Map();
    const refuseCall = () => {
      throw new DOMException("denied", "SecurityError");
    };

    return {
      writes: [],
      getItem(key) {
        if (refuse) refuseCall();

        return values.has(key) ? values.get(key) : null;
      },
      setItem(key, value) {
        if (refuse) refuseCall();

        this.writes.push([key, value]);
        values.set(key, String(value));
      },
    };
  }

  beforeEach(() => {
    frames = [];
    storage = fakeStorage();
    vi.stubGlobal("sessionStorage", storage);
    vi.stubGlobal("localStorage", fakeStorage());
    vi.stubGlobal("requestAnimationFrame", (fn) => frames.push(fn));
    vi.stubGlobal("cancelAnimationFrame", vi.fn());
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  // jsdom has no layout, so `scrollTop` is held on the element by hand and every write recorded.
  function nav() {
    document.body.innerHTML = `
      <nav id="admin-sidebar-nav">
        <a href="/admin/dashboard/runtime/pages">Pages</a>
        <a href="/admin/dashboard/runtime/sites" aria-current="page">Sites</a>
      </nav>`;

    const el = document.querySelector("nav");
    const writes = [];
    let top = 0;

    Object.defineProperty(el, "scrollTop", {
      configurable: true,
      get: () => top,
      set: (value) => {
        top = value;
        writes.push(value);
      },
    });

    const active = el.querySelector("[aria-current='page']");
    active.scrollIntoView = vi.fn();

    return { el, writes, active };
  }

  // `this.js()` as LiveView gives it to a hook, applied straight to the element.
  const js = {
    setAttribute: (el, name, value) => el.setAttribute(name, value),
    addClass: (el, name) => el.classList.add(name),
    removeClass: (el, name) => el.classList.remove(name),
  };

  function mount(el) {
    const hook = Object.create(AdminHooks.SidebarScroll);

    hook.el = el;
    hook.js = () => js;
    hook.mounted();

    return hook;
  }

  function flush() {
    const pending = frames;

    frames = [];
    pending.forEach((fn) => fn(0));
  }

  test("puts a new nav back at the position the last one was left at, then shows the active link", () => {
    storage.setItem(KEY, "240");
    const { el, writes, active } = nav();

    mount(el);

    expect(writes).toEqual([240]);
    expect(active.scrollIntoView).toHaveBeenCalledWith({ block: "nearest" });
  });

  test("with nothing remembered, shows the active link without moving the rest", () => {
    const { el, writes, active } = nav();

    mount(el);

    expect(writes).toEqual([]);
    expect(active.scrollIntoView).toHaveBeenCalledWith({ block: "nearest" });
  });

  test("treats a remembered value that is not a number as nothing remembered", () => {
    storage.setItem(KEY, "top");
    const { el, writes, active } = nav();

    mount(el);

    expect(writes).toEqual([]);
    expect(active.scrollIntoView).toHaveBeenCalledWith({ block: "nearest" });
  });

  test("remembers where the reader scrolled, once a frame however many scroll events fire", () => {
    const { el } = nav();

    mount(el);
    el.scrollTop = 120;
    el.dispatchEvent(new Event("scroll"));
    el.scrollTop = 180;
    el.dispatchEvent(new Event("scroll"));

    expect(frames).toHaveLength(1);

    flush();

    expect(storage.writes).toEqual([[KEY, "180"]]);
  });

  test("keeps the last position when the nav was swapped out before its frame ran", () => {
    storage.setItem(KEY, "300");
    storage.writes = [];
    const { el } = nav();

    mount(el);
    el.dispatchEvent(new Event("scroll"));
    el.remove();
    flush();

    expect(storage.writes).toEqual([]);
    expect(storage.getItem(KEY)).toBe("300");
  });

  test("stops listening and drops a pending frame once destroyed", () => {
    const { el } = nav();
    const hook = mount(el);

    el.dispatchEvent(new Event("scroll"));
    hook.destroyed();

    expect(cancelAnimationFrame).toHaveBeenCalledTimes(1);

    frames = [];
    el.dispatchEvent(new Event("scroll"));

    expect(frames).toHaveLength(0);
  });

  test("works without storage, as in a private window", () => {
    storage = fakeStorage({ refuse: true });
    vi.stubGlobal("sessionStorage", storage);
    const { el, active } = nav();

    expect(() => mount(el)).not.toThrow();
    expect(active.scrollIntoView).toHaveBeenCalledWith({ block: "nearest" });

    el.dispatchEvent(new Event("scroll"));

    expect(frames).toHaveLength(1);
    expect(() => flush()).not.toThrow();
    expect(storage.writes).toEqual([]);
  });
});

// A folded group or branch is put back on the fresh nav a live navigation or a reload draws, except
// the one that holds the open page.
describe("SidebarScroll folds", () => {
  const FOLDS = "admin-sidebar:folds";
  let local;

  const js = {
    setAttribute: (el, name, value) => el.setAttribute(name, value),
    addClass: (el, name) => el.classList.add(name),
    removeClass: (el, name) => el.classList.remove(name),
  };

  beforeEach(() => {
    const values = new Map();

    local = {
      getItem: (key) => (values.has(key) ? values.get(key) : null),
      setItem: (key, value) => values.set(key, String(value)),
    };

    vi.stubGlobal("localStorage", local);
    vi.stubGlobal("sessionStorage", { getItem: () => null, setItem: () => {} });
    vi.stubGlobal("requestAnimationFrame", vi.fn());
    vi.stubGlobal("cancelAnimationFrame", vi.fn());
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  function nav() {
    document.body.innerHTML = `
      <nav id="admin-sidebar-nav">
        <button data-fold aria-expanded="true" aria-controls="sb-runtime">Runtime</button>
        <div id="sb-runtime"><a href="/admin/dashboard/runtime/pages">Pages</a></div>
        <button data-fold aria-expanded="true" aria-controls="sb-plugins">Plugins</button>
        <div id="sb-plugins">
          <a href="/admin/dashboard/shop">Shop</a>
          <button data-fold aria-expanded="false" aria-controls="sbi-shop">Shop</button>
          <div id="sbi-shop" class="hidden">
            <a href="/admin/dashboard/shop/orders" aria-current="page">Orders</a>
          </div>
        </div>
      </nav>`;

    const el = document.querySelector("nav");
    el.querySelectorAll("a").forEach((link) => (link.scrollIntoView = vi.fn()));

    return el;
  }

  function mount(el) {
    const hook = Object.create(AdminHooks.SidebarScroll);

    hook.el = el;
    hook.js = () => js;
    hook.mounted();

    return hook;
  }

  const button = (el, id) => el.querySelector(`[aria-controls='${id}']`);
  const folded = (id) => document.getElementById(id).classList.contains("hidden");

  test("remembers a fold as the state the click leads to", () => {
    const el = nav();
    mount(el);

    button(el, "sb-runtime").click();

    expect(JSON.parse(local.getItem(FOLDS))).toEqual({ "sb-runtime": false });
  });

  test("puts a remembered fold back on a fresh nav", () => {
    local.setItem(FOLDS, JSON.stringify({ "sb-runtime": false }));
    const el = nav();

    mount(el);

    expect(folded("sb-runtime")).toBe(true);
    expect(button(el, "sb-runtime").getAttribute("aria-expanded")).toBe("false");
    expect(folded("sb-plugins")).toBe(false);
  });

  test("keeps the group and branch of the open page open, whatever was remembered", () => {
    local.setItem(FOLDS, JSON.stringify({ "sb-plugins": false, "sbi-shop": false }));
    const el = nav();

    // The server draws the branch of the open page open.
    document.getElementById("sbi-shop").classList.remove("hidden");
    button(el, "sbi-shop").setAttribute("aria-expanded", "true");

    mount(el);

    expect(folded("sb-plugins")).toBe(false);
    expect(folded("sbi-shop")).toBe(false);
    expect(button(el, "sbi-shop").getAttribute("aria-expanded")).toBe("true");
  });

  test("never remembers a branch under an entry, so it is closed on every load", () => {
    const el = nav();
    mount(el);

    button(el, "sbi-shop").click();
    expect(local.getItem(FOLDS)).toBe(null);

    local.setItem(FOLDS, JSON.stringify({ "sbi-shop": true }));
    const fresh = nav();
    fresh.querySelector("[aria-current]").removeAttribute("aria-current");
    mount(fresh);

    expect(folded("sbi-shop")).toBe(true);
    expect(button(fresh, "sbi-shop").getAttribute("aria-expanded")).toBe("false");
  });

  test("ignores a remembered value that is not a map of folds", () => {
    local.setItem(FOLDS, "[1,2]");
    const el = nav();

    expect(() => mount(el)).not.toThrow();
    expect(folded("sb-runtime")).toBe(false);
  });

  test("stops remembering once destroyed", () => {
    const el = nav();
    mount(el).destroyed();

    button(el, "sb-runtime").click();

    expect(local.getItem(FOLDS)).toBe(null);
  });

  // The bell's "What needs you" groups keep their fold through the same map.
  test("RememberFolds keeps a bell group folded on the next page", () => {
    const bell = () => {
      document.body.innerHTML = `
        <div id="topbar-needs">
          <button data-fold aria-expanded="true" aria-controls="topbar-needs-shop">Shop</button>
          <div id="topbar-needs-shop"><a href="/admin/dashboard/shop/refunds">Refunds</a></div>
        </div>`;

      const hook = Object.create(AdminHooks.RememberFolds);
      hook.el = document.getElementById("topbar-needs");
      hook.js = () => js;
      hook.mounted();

      return hook;
    };

    const first = bell();
    button(first.el, "topbar-needs-shop").click();
    expect(JSON.parse(local.getItem(FOLDS))).toEqual({ "topbar-needs-shop": false });

    first.destroyed();
    const next = bell();

    expect(folded("topbar-needs-shop")).toBe(true);
    expect(button(next.el, "topbar-needs-shop").getAttribute("aria-expanded")).toBe("false");
  });
});

// A part dragged in the content editor's settings: the page is put back as it was, and the server
// is told the part it was dropped beside, which draws the new order.
describe("ContentParts", () => {
  function mounted() {
    document.body.innerHTML = `
      <div id="parts" data-target="#picker">
        <section data-content-part="r-0">A</section>
        <div data-content-part="r-2">B</div>
        <section data-content-part="r-4">C</section>
      </div>`;

    const hook = Object.create(AdminHooks.ContentParts);
    hook.el = document.getElementById("parts");
    hook.pushes = [];
    hook.pushEventTo = (target, event, payload) => hook.pushes.push({ target, event, payload });
    hook.mounted();

    return hook;
  }

  const order = (hook) => hook.parts().map((el) => el.dataset.contentPart);

  // What Sortable leaves in the page at the end of a drag from `from` to `to`.
  function drag(hook, from, to) {
    const parts = hook.parts();
    const item = parts[from];
    const options = hook.sorter.options;

    options.onStart({ item });
    item.remove();
    hook.el.insertBefore(item, hook.parts()[to] || null);
    options.onEnd({ item, oldDraggableIndex: from, newDraggableIndex: to });
  }

  test("a part dragged down names the one it now follows", () => {
    const hook = mounted();
    drag(hook, 0, 2);

    expect(hook.pushes).toEqual([
      { target: "#picker", event: "part_move", payload: { path: "r-0", to: "r-4" } },
    ]);
    expect(order(hook)).toEqual(["r-0", "r-2", "r-4"]);
  });

  test("a part dragged up names the one it now goes before", () => {
    const hook = mounted();
    drag(hook, 2, 1);

    expect(hook.pushes).toEqual([
      { target: "#picker", event: "part_move", payload: { path: "r-4", to: "r-2" } },
    ]);
    expect(order(hook)).toEqual(["r-0", "r-2", "r-4"]);
  });

  test("a part dropped where it was sends nothing", () => {
    const hook = mounted();
    drag(hook, 1, 1);

    expect(hook.pushes).toEqual([]);
  });

  test("drags by its grip alone", () => {
    const hook = mounted();

    expect(hook.sorter.options.handle).toBe("[data-part='grip']");
    expect(hook.sorter.options.draggable).toBe("[data-content-part]");
    hook.destroyed();
  });
});

// "Add Site" opens a form that starts with the browser's time zone, which only a script can read.
describe("BrowserZone", () => {
  test("puts the browser's zone on the click, and again after a patch took it off", () => {
    document.body.innerHTML = `<button id="site-add"></button>`;
    const hook = Object.create(AdminHooks.BrowserZone);
    hook.el = document.getElementById("site-add");
    const zone = Intl.DateTimeFormat().resolvedOptions().timeZone;

    hook.mounted();
    expect(hook.el.getAttribute("phx-value-time_zone")).toBe(zone);

    hook.el.removeAttribute("phx-value-time_zone");
    hook.updated();
    expect(hook.el.getAttribute("phx-value-time_zone")).toBe(zone);
  });
});

// The preview modal's "Loading the preview…" sits behind the frame; a page with no background of its
// own showed it through, so it goes when the frame has loaded, and comes back with a new frame.
describe("PreviewFrame", () => {
  function frame(id) {
    return `<div data-preview-spinner id="spinner-${id}"></div><iframe id="frame-${id}"></iframe>`;
  }

  function mount(id) {
    document.body.innerHTML = `<div id="wrap">${frame(id)}</div>`;

    const hook = Object.create(AdminHooks.PreviewFrame);
    hook.el = document.getElementById("wrap");
    hook.mounted();

    return hook;
  }

  const spinner = () => document.querySelector("[data-preview-spinner]");

  test("shows the note until the frame loads, then hides it", () => {
    mount("a");
    expect(spinner().hidden).toBe(false);

    document.querySelector("iframe").dispatchEvent(new Event("load"));
    expect(spinner().hidden).toBe(true);
  });

  test("keeps the note hidden across a patch that redraws it for the same frame", () => {
    const hook = mount("a");
    const iframe = document.querySelector("iframe");
    iframe.dispatchEvent(new Event("load"));

    spinner().replaceWith(Object.assign(document.createElement("div"), { id: "spinner-a" }));
    document.getElementById("spinner-a").setAttribute("data-preview-spinner", "");
    hook.updated();

    expect(spinner().hidden).toBe(true);
  });

  test("shows the note again for a new frame, until that one loads", () => {
    const hook = mount("a");
    document.querySelector("iframe").dispatchEvent(new Event("load"));

    hook.el.innerHTML = frame("b");
    hook.updated();
    expect(spinner().hidden).toBe(false);

    document.querySelector("iframe").dispatchEvent(new Event("load"));
    expect(spinner().hidden).toBe(true);
  });
});

// The end time is sent once; the text ticks in the browser and stops at the end.
describe("Countdown", () => {
  beforeEach(() => vi.useFakeTimers({ now: Date.parse("2026-12-02T10:00:00Z") }));
  afterEach(() => vi.useRealTimers());

  function mount(datetime, done, warn) {
    document.body.innerHTML = `<time datetime="${datetime}" ${done ? `data-done="${done}"` : ""} ${warn ? `data-warn="${warn}"` : ""}>…</time>`;

    const hook = Object.create(AdminHooks.Countdown);
    hook.el = document.querySelector("time");
    hook.mounted();

    return hook;
  }

  test("says what is left, and ticks every second", () => {
    const hook = mount("2026-12-02T10:01:05Z");
    expect(hook.el.textContent).toBe("1m 05s");

    vi.advanceTimersByTime(6000);
    expect(hook.el.textContent).toBe("59s");
    hook.destroyed();
  });

  test("days and hours for a far end", () => {
    const hook = mount("2026-12-04T13:30:00Z");
    expect(hook.el.textContent).toBe("2d 3h");
    hook.destroyed();
  });

  test("marks itself as a warning once the time left drops under data-warn", () => {
    const hook = mount("2026-12-02T10:01:05Z", null, 60);
    expect(hook.el.hasAttribute("data-warning")).toBe(false);

    vi.advanceTimersByTime(5000);
    expect(hook.el.hasAttribute("data-warning")).toBe(false);

    vi.advanceTimersByTime(1000);
    expect(hook.el.hasAttribute("data-warning")).toBe(true);
    hook.destroyed();
  });

  test("puts the warning back after the server writes over its attributes", () => {
    const hook = mount("2026-12-02T10:00:30Z", null, 3600);
    expect(hook.el.hasAttribute("data-warning")).toBe(true);

    hook.el.removeAttribute("data-warning");
    hook.updated();
    expect(hook.el.hasAttribute("data-warning")).toBe(true);
    hook.destroyed();
  });

  test("never warns without data-warn", () => {
    const hook = mount("2026-12-02T10:00:30Z");
    expect(hook.el.hasAttribute("data-warning")).toBe(false);
    hook.destroyed();
  });

  test("says its done words once the end has passed", () => {
    const hook = mount("2026-12-02T10:00:02Z", "Expired");
    vi.advanceTimersByTime(3000);
    expect(hook.el.textContent).toBe("Expired");
    hook.destroyed();
  });

  function mountWith(datetime, attrs) {
    document.body.innerHTML = `<time datetime="${datetime}" ${attrs}>first</time>`;

    const hook = Object.create(AdminHooks.Countdown);
    hook.el = document.querySelector("time");
    hook.mounted();

    return hook;
  }

  const words = `data-seconds="%{s} s" data-minutes="%{m} min" data-hours="%{h} h %{m} min"`;

  test("says the time in the page's words, the biggest given unit counting all above it", () => {
    const far = mountWith("2026-12-04T12:03:00Z", words);
    expect(far.el.textContent).toBe("50 h 3 min");
    far.destroyed();

    const near = mountWith("2026-12-02T10:01:05Z", words);
    expect(near.el.textContent).toBe("1 min");

    vi.advanceTimersByTime(6000);
    expect(near.el.textContent).toBe("59 s");
    near.destroyed();
  });

  test("keeps the page's sentence and only changes the time in it", () => {
    const hook = mountWith("2026-12-02T10:00:45Z", `${words} data-text="Soonest: %{time} left"`);
    expect(hook.el.textContent).toBe("Soonest: 45 s left");
    hook.destroyed();
  });

  test("leaves the server's words while more than data-within is left, then ticks", () => {
    const hook = mountWith("2026-12-02T10:01:02Z", `${words} data-within="60"`);
    expect(hook.el.textContent).toBe("first");

    vi.advanceTimersByTime(2000);
    expect(hook.el.textContent).toBe("first");

    vi.advanceTimersByTime(1000);
    expect(hook.el.textContent).toBe("59 s");
    hook.destroyed();
  });

  test("countdownText fills two-digit and missing units, and keeps English without words", () => {
    const ms = (2 * 3600 + 5 * 60 + 7) * 1000;

    expect(countdownText(ms)).toBe("2h 5m");
    expect(countdownText(ms, { hours: "%{hh}:%{mm}:%{ss}" })).toBe("02:05:07");
    expect(countdownText(30_000, { hours: "%{h} h %{m} min" })).toBe("0 h 0 min");
    expect(countdownText(ms, { minutes: "%{m} min %{x}" })).toBe("125 min %{x}");
  });
});

describe("mishka:copy", () => {
  test("copies the event's text, else the element's data-copy", async () => {
    const writeText = vi.fn(() => Promise.resolve());
    Object.defineProperty(navigator, "clipboard", { value: { writeText }, configurable: true });

    document.body.innerHTML = `<button data-copy="run-48214">Copy</button>`;
    const button = document.querySelector("button");

    button.dispatchEvent(new CustomEvent("mishka:copy", { bubbles: true, detail: { text: "#48,214" } }));
    button.dispatchEvent(new CustomEvent("mishka:copy", { bubbles: true }));

    expect(writeText.mock.calls).toEqual([["#48,214"], ["run-48214"]]);
  });
});

// A live link to a #hash: LiveView scrolls one frame after the page joins, so a target the page
// draws after an async read is scrolled to once it appears, and only while the reader has not moved.
describe("scrollToLateTarget", () => {
  const settled = () => Promise.resolve();
  let scrolled;

  beforeEach(() => {
    scrolled = [];
    Element.prototype.scrollIntoView = function () {
      scrolled.push(this.id);
    };
  });

  afterEach(() => {
    window.history.replaceState(null, "", "/");
    delete Element.prototype.scrollIntoView;
  });

  function later(id) {
    const section = document.createElement("section");
    section.id = id;
    document.body.appendChild(section);
  }

  test("scrolls to the hash's target once the page draws it", async () => {
    window.history.replaceState(null, "", "/admin/dashboard/automation/trust#trust-blocked");
    document.body.innerHTML = `<main id="page">Loading</main>`;

    expect(scrollToLateTarget()).toBeTypeOf("function");
    later("trust-ledger");
    await settled();
    expect(scrolled).toEqual([]);

    later("trust-blocked");
    await settled();
    expect(scrolled).toEqual(["trust-blocked"]);

    later("trust-blocked-again");
    await settled();
    expect(scrolled).toEqual(["trust-blocked"]);
  });

  test("leaves a target already drawn, and an address with no hash, to LiveView", () => {
    window.history.replaceState(null, "", "/x#here");
    document.body.innerHTML = `<section id="here"></section>`;
    expect(scrollToLateTarget()).toBeNull();

    window.history.replaceState(null, "", "/x");
    expect(scrollToLateTarget()).toBeNull();
    expect(scrolled).toEqual([]);
  });

  test("stops watching at the next navigation or once the reader scrolls", async () => {
    for (const event of ["phx:page-loading-start", "wheel"]) {
      window.history.replaceState(null, "", "/x#late");
      document.body.innerHTML = "";

      scrollToLateTarget();
      window.dispatchEvent(new Event(event));
      later("late");
      await settled();
    }

    expect(scrolled).toEqual([]);
  });

  test("stops watching after its wait", async () => {
    vi.useFakeTimers();
    window.history.replaceState(null, "", "/x#late");
    document.body.innerHTML = "";

    scrollToLateTarget(document, 50);
    vi.advanceTimersByTime(50);
    vi.useRealTimers();
    later("late");
    await settled();

    expect(scrolled).toEqual([]);
  });
});

// The box measures itself to fit the drawing, reads a pinch, and drags with a mouse; it tells the
// page each fit and each pinched zoom, and the page keeps the zoom it answers.
describe("PanZoom", () => {
  function box({ width = 360, drawing = 1048, min = "", overflow = "auto" } = {}) {
    document.body.innerHTML = `
      <div id="view" style="overflow: ${overflow}" data-zoom-width="${drawing}" data-zoom-event="map_zoom" data-zoom-min="${min}">
        <div id="inner" style="zoom: 0.5"><button id="node">A box</button></div>
      </div>`;

    const el = document.getElementById("view");
    Object.defineProperty(el, "clientWidth", { configurable: true, get: () => width });
    el.getBoundingClientRect = () => ({ left: 0, top: 0, width, height: 300 });

    const hook = Object.create(AdminHooks.PanZoom);
    const sent = [];

    hook.el = el;
    hook.pushEvent = (event, payload) => sent.push([event, payload]);
    hook.mounted();

    return { el, hook, sent };
  }

  const pointer = (type, init) =>
    new PointerEvent(type, { bubbles: true, cancelable: true, button: 0, ...init });

  test("fits the drawing to the box's width and tells the page once", () => {
    const { el, hook, sent } = box({ width: 360, drawing: 1048 });

    expect(el.style.getPropertyValue("--pz-fit")).toBe("0.344");
    expect(sent).toEqual([["map_zoom", { fit: 0.344 }]]);

    hook.measure();
    expect(sent.length).toBe(1);
    hook.destroyed();
  });

  test("a box wider than the drawing fits it at 1", () => {
    const { sent, hook } = box({ width: 1200, drawing: 1048 });

    expect(sent).toEqual([["map_zoom", { fit: 1 }]]);
    hook.destroyed();
  });

  test("a pinch zooms while the fingers move and sends the zoom when they lift", () => {
    const { el, hook, sent } = box({ min: "0.25" });

    el.dispatchEvent(pointer("pointerdown", { pointerId: 1, pointerType: "touch", clientX: 100, clientY: 100 }));
    el.dispatchEvent(pointer("pointerdown", { pointerId: 2, pointerType: "touch", clientX: 200, clientY: 100 }));
    window.dispatchEvent(pointer("pointermove", { pointerId: 2, pointerType: "touch", clientX: 300, clientY: 100 }));

    expect(el.dataset.pinching).toBe("true");
    expect(Number(el.style.getPropertyValue("--pz-pinch"))).toBeCloseTo(1, 3);

    window.dispatchEvent(pointer("pointerup", { pointerId: 2, pointerType: "touch" }));

    expect(el.dataset.pinching).toBeUndefined();
    expect(sent.at(-1)).toEqual(["map_zoom", { zoom: 1 }]);
    expect(document.getElementById("inner").style.getPropertyValue("--pz-zoom")).toBe("1");
    hook.destroyed();
  });

  test("a pinch stays between the least and the most zoom", () => {
    const { el, hook, sent } = box({ min: "0.25" });

    el.dispatchEvent(pointer("pointerdown", { pointerId: 1, pointerType: "touch", clientX: 0, clientY: 0 }));
    el.dispatchEvent(pointer("pointerdown", { pointerId: 2, pointerType: "touch", clientX: 100, clientY: 0 }));
    window.dispatchEvent(pointer("pointermove", { pointerId: 2, pointerType: "touch", clientX: 1000, clientY: 0 }));
    window.dispatchEvent(pointer("pointerup", { pointerId: 2, pointerType: "touch" }));

    expect(sent.at(-1)).toEqual(["map_zoom", { zoom: 2 }]);
    hook.destroyed();
  });

  test("a mouse drag scrolls the box and swallows the click it ends with", () => {
    const { el, hook } = box();
    const clicked = vi.fn();

    document.getElementById("node").addEventListener("click", clicked);
    el.scrollLeft = 100;
    el.scrollTop = 50;

    el.dispatchEvent(pointer("pointerdown", { pointerId: 9, pointerType: "mouse", clientX: 200, clientY: 200 }));
    window.dispatchEvent(pointer("pointermove", { pointerId: 9, pointerType: "mouse", clientX: 150, clientY: 180 }));
    window.dispatchEvent(pointer("pointerup", { pointerId: 9, pointerType: "mouse" }));
    document.getElementById("node").click();

    expect([el.scrollLeft, el.scrollTop]).toEqual([150, 70]);
    expect(clicked).not.toHaveBeenCalled();

    document.getElementById("node").click();
    expect(clicked).toHaveBeenCalledTimes(1);
    hook.destroyed();
  });

  test("a box that does not scroll neither drags nor pinches", () => {
    const { el, hook, sent } = box({ overflow: "visible" });
    const clicked = vi.fn();

    document.getElementById("node").addEventListener("click", clicked);
    el.dispatchEvent(pointer("pointerdown", { pointerId: 9, pointerType: "mouse", clientX: 200, clientY: 200 }));
    window.dispatchEvent(pointer("pointermove", { pointerId: 9, pointerType: "mouse", clientX: 100, clientY: 100 }));
    window.dispatchEvent(pointer("pointerup", { pointerId: 9, pointerType: "mouse" }));
    document.getElementById("node").click();

    el.dispatchEvent(pointer("pointerdown", { pointerId: 1, pointerType: "touch", clientX: 0, clientY: 0 }));
    el.dispatchEvent(pointer("pointerdown", { pointerId: 2, pointerType: "touch", clientX: 100, clientY: 0 }));
    window.dispatchEvent(pointer("pointermove", { pointerId: 2, pointerType: "touch", clientX: 300, clientY: 0 }));
    window.dispatchEvent(pointer("pointerup", { pointerId: 2, pointerType: "touch" }));

    expect([el.scrollLeft, el.scrollTop]).toEqual([0, 0]);
    expect(clicked).toHaveBeenCalledTimes(1);
    expect(el.dataset.pinching).toBeUndefined();
    expect(sent.length).toBe(1);
    hook.destroyed();
  });

  test("a pen drag scrolls the box like a mouse drag", () => {
    const { el, hook } = box();

    el.scrollLeft = 100;
    el.dispatchEvent(pointer("pointerdown", { pointerId: 5, pointerType: "pen", clientX: 200, clientY: 200 }));
    window.dispatchEvent(pointer("pointermove", { pointerId: 5, pointerType: "pen", clientX: 150, clientY: 200 }));
    window.dispatchEvent(pointer("pointerup", { pointerId: 5, pointerType: "pen" }));

    expect(el.scrollLeft).toBe(150);
    hook.destroyed();
  });

  test("the box goes back to its top left corner when the page turns it fitted, not otherwise", () => {
    const { el, hook } = box();

    el.scrollLeft = 80;
    el.scrollTop = 59;
    hook.updated();
    expect([el.scrollLeft, el.scrollTop]).toEqual([80, 59]);

    el.dataset.zoomFit = "true";
    hook.updated();
    expect([el.scrollLeft, el.scrollTop]).toEqual([0, 0]);

    el.scrollTop = 10;
    hook.updated();
    expect(el.scrollTop).toBe(10);

    el.dataset.zoomFit = "false";
    hook.updated();
    el.scrollTop = 20;
    el.dataset.zoomFit = "true";
    hook.updated();
    expect(el.scrollTop).toBe(0);
    hook.destroyed();
  });

  test("a link in the box is not dragged away", () => {
    const { el, hook } = box();
    const drag = new Event("dragstart", { bubbles: true, cancelable: true });

    document.getElementById("node").dispatchEvent(drag);

    expect(drag.defaultPrevented).toBe(true);
    hook.destroyed();
  });

  describe("wheel", () => {
    const wheel = (el, init) => {
      const event = new WheelEvent("wheel", { bubbles: true, cancelable: true, deltaMode: 0, ...init });

      el.dispatchEvent(event);
      return event;
    };

    beforeEach(() => vi.useFakeTimers());
    afterEach(() => vi.useRealTimers());

    test("Ctrl with the wheel zooms in and out, stops the page zoom, and sends the zoom once it is still", () => {
      const { el, hook, sent } = box({ min: "0.25" });

      const zoomIn = wheel(el, { ctrlKey: true, deltaY: -50, clientX: 100, clientY: 100 });

      expect(zoomIn.defaultPrevented).toBe(true);
      expect(el.dataset.pinching).toBe("true");
      expect(Number(el.style.getPropertyValue("--pz-pinch"))).toBeCloseTo(0.5 * Math.exp(0.3), 3);
      expect(sent.length).toBe(1);

      wheel(el, { ctrlKey: true, deltaY: 50, clientX: 100, clientY: 100 });
      wheel(el, { ctrlKey: true, deltaY: 50, clientX: 100, clientY: 100 });
      expect(Number(el.style.getPropertyValue("--pz-pinch"))).toBeCloseTo(0.5 * Math.exp(-0.3), 3);

      vi.advanceTimersByTime(150);

      expect(el.dataset.pinching).toBeUndefined();
      expect(sent.at(-1)).toEqual(["map_zoom", { zoom: 0.37 }]);
      expect(document.getElementById("inner").style.getPropertyValue("--pz-zoom")).toBe("0.37");
      hook.destroyed();
    });

    test("Cmd with the wheel zooms too, and a trackpad pinch (ctrlKey, small delta) zooms a little", () => {
      const { el, hook, sent } = box({ min: "0.25" });

      expect(wheel(el, { metaKey: true, deltaY: -50 }).defaultPrevented).toBe(true);
      vi.advanceTimersByTime(150);
      expect(sent.at(-1)[1].zoom).toBeGreaterThan(0.5);

      wheel(el, { ctrlKey: true, deltaY: -2 });
      vi.advanceTimersByTime(150);
      expect(sent.at(-1)[1].zoom).toBeCloseTo(0.5 * Math.exp(0.012), 3);
      hook.destroyed();
    });

    test("a wheel without Ctrl or Cmd is left to scroll", () => {
      const { el, hook, sent } = box();
      const event = wheel(el, { deltaY: -100, shiftKey: true });

      expect(event.defaultPrevented).toBe(false);
      expect(el.dataset.pinching).toBeUndefined();
      vi.advanceTimersByTime(500);
      expect(sent.length).toBe(1);
      hook.destroyed();
    });

    test("a box that does not scroll leaves the wheel to the browser", () => {
      const { el, hook, sent } = box({ overflow: "visible" });
      const event = wheel(el, { ctrlKey: true, deltaY: -100 });

      expect(event.defaultPrevented).toBe(false);
      vi.advanceTimersByTime(500);
      expect(sent.length).toBe(1);
      hook.destroyed();
    });

    test("the point under the pointer stays put", () => {
      const { el, hook } = box({ min: "0.25" });

      el.scrollLeft = 100;
      el.scrollTop = 40;
      wheel(el, { ctrlKey: true, deltaY: -50, clientX: 200, clientY: 120 });

      const ratio = Math.exp(0.3);

      expect(el.scrollLeft).toBeCloseTo((100 + 200) * ratio - 200, 3);
      expect(el.scrollTop).toBeCloseTo((40 + 120) * ratio - 120, 3);
      hook.destroyed();
    });

    test("the zoom stays between the least and the most", () => {
      const { el, hook, sent } = box({ min: "0.25" });

      for (let i = 0; i < 30; i++) wheel(el, { ctrlKey: true, deltaY: -100 });
      vi.advanceTimersByTime(150);
      expect(sent.at(-1)).toEqual(["map_zoom", { zoom: 2 }]);

      for (let i = 0; i < 60; i++) wheel(el, { ctrlKey: true, deltaY: 100 });
      vi.advanceTimersByTime(150);
      expect(sent.at(-1)).toEqual(["map_zoom", { zoom: 0.25 }]);
      hook.destroyed();
    });

    test("a wheel that cannot zoom further sends nothing", () => {
      const { el, hook, sent } = box({ min: "0.5" });

      wheel(el, { ctrlKey: true, deltaY: 100 });
      vi.advanceTimersByTime(150);

      expect(sent.length).toBe(1);
      expect(el.dataset.pinching).toBeUndefined();
      hook.destroyed();
    });

    test("a wheel in lines or pages is read as pixels", () => {
      const { el, hook } = box({ min: "0.25" });

      wheel(el, { ctrlKey: true, deltaMode: 1, deltaY: -1 });
      expect(Number(el.style.getPropertyValue("--pz-pinch"))).toBeCloseTo(0.5 * Math.exp(0.096), 3);
      hook.destroyed();
    });
  });

  test("a mouse press that barely moves is a click", () => {
    const { el, hook } = box();
    const clicked = vi.fn();

    document.getElementById("node").addEventListener("click", clicked);
    el.dispatchEvent(pointer("pointerdown", { pointerId: 9, pointerType: "mouse", clientX: 200, clientY: 200 }));
    window.dispatchEvent(pointer("pointermove", { pointerId: 9, pointerType: "mouse", clientX: 202, clientY: 201 }));
    window.dispatchEvent(pointer("pointerup", { pointerId: 9, pointerType: "mouse" }));
    document.getElementById("node").click();

    expect(clicked).toHaveBeenCalledTimes(1);
    hook.destroyed();
  });
});
