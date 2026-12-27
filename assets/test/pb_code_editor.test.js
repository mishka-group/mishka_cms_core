// SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
//
// SPDX-License-Identifier: Apache-2.0

import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";

// WHAT A CODE BOX DOES WHEN CODEMIRROR DOES NOT ARRIVE. The editor is not in the admin bundle; it is
// a second script fetched the first time a box appears. So there is a window in which it can fail —
// a rebuild of the bundle under an open tab, a restart between the page load and the first box — and
// the question these answer is whether that failure is survivable or terminal.
//
// It was terminal. The promise was cached whatever became of it, so one bad fetch turned every code
// box in that tab into a plain textarea, permanently, through live navigation and every reselection,
// and only a browser reload put it back. That is the shape of the bug reported as "the editor stopped
// showing code" — and the shape of the fix that closed it is: the next box tries again.

function scripts() {
  return Array.from(document.head.querySelectorAll("script"));
}

function pending() {
  const list = scripts();

  return list[list.length - 1];
}

async function loader() {
  vi.resetModules();

  return await import("../js/pb_code_editor.js");
}

beforeEach(() => {
  document.head.innerHTML = '<meta name="pb-code-editor-src" content="/assets/js/code_editor.js" />';
  delete window.PbCodeMirror;
});

afterEach(() => {
  document.head.innerHTML = "";
  delete window.PbCodeMirror;
});

describe("fetching the editor", () => {
  test("a box that loads it gets what the bundle defined", async () => {
    const { loadEditor } = await loader();
    const promise = loadEditor();

    window.PbCodeMirror = { create: () => {} };
    pending().onload();

    await expect(promise).resolves.toBe(window.PbCodeMirror);
  });

  test("a bundle that loads without defining anything is a failure, not a success", async () => {
    const { loadEditor } = await loader();
    const promise = loadEditor();

    pending().onload();

    await expect(promise).rejects.toThrow("without PbCodeMirror");
  });

  test("two boxes mounting together share one request", async () => {
    const { loadEditor } = await loader();

    const first = loadEditor();
    const second = loadEditor();

    expect(scripts()).toHaveLength(1);

    window.PbCodeMirror = { create: () => {} };
    pending().onload();

    await expect(first).resolves.toBe(await second);
  });

  // THE REGRESSION. Before, this second call returned the first call's settled rejection and no
  // second request was ever made.
  test("and a box opened after a failure tries again", async () => {
    const { loadEditor } = await loader();

    const failed = loadEditor();

    pending().onerror();
    await expect(failed).rejects.toThrow("could not load");

    expect(scripts()).toHaveLength(0);

    const retry = loadEditor();

    expect(scripts()).toHaveLength(1);

    window.PbCodeMirror = { create: () => {} };
    pending().onload();

    await expect(retry).resolves.toBe(window.PbCodeMirror);
  });

  // A TRUNCATED FILE IS A 200 WITH AN ETAG. Asking for the same address again is answered out of the
  // cache with the same broken bytes, so the retry has to be a different request.
  test("and asks for it at an address the cache cannot answer", async () => {
    const { loadEditor } = await loader();

    const failed = loadEditor();
    const src = pending().src;

    pending().onerror();
    await expect(failed).rejects.toThrow();

    loadEditor();

    expect(pending().src).not.toBe(src);
    expect(pending().src).toContain("retry=");
  });

  test("no address published, no request attempted", async () => {
    document.head.innerHTML = "";

    const { loadEditor } = await loader();

    await expect(loadEditor()).rejects.toThrow("no pb-code-editor-src meta tag");
    expect(scripts()).toHaveLength(0);
  });
});

// A handler the Code window adds or points at is marked `data-focus`, and takes the cursor.
describe("a box the server focuses", () => {
  function box(focused) {
    const el = document.createElement("div");
    if (focused) el.setAttribute("data-focus", "");
    el.innerHTML = "<textarea>IO.inspect(params)</textarea>";
    document.body.appendChild(el);

    return el;
  }

  async function mount(el) {
    const { PbCodeEditor } = await loader();
    const hook = Object.assign(Object.create(PbCodeEditor), { el });

    hook.mounted();
    await new Promise((resolve) => setTimeout(resolve, 0));

    return hook;
  }

  beforeEach(() => {
    Element.prototype.scrollIntoView = vi.fn();
  });

  afterEach(() => {
    document.body.innerHTML = "";
    delete Element.prototype.scrollIntoView;
  });

  test("scrolls into view and focuses the editor", async () => {
    const view = { focus: vi.fn(), destroy: () => {} };
    window.PbCodeMirror = { create: () => view };
    const el = box(true);

    await mount(el);

    expect(view.focus).toHaveBeenCalled();
    expect(el.scrollIntoView).toHaveBeenCalled();
  });

  test("focuses the plain box when the editor does not load", async () => {
    const el = box(true);
    const hook = await mount(el);

    pending().onerror();
    await new Promise((resolve) => setTimeout(resolve, 0));

    expect(document.activeElement).toBe(el.querySelector("textarea"));
    expect(hook.view).toBeUndefined();
  });

  test("and a box nobody focused is left alone", async () => {
    const view = { focus: vi.fn(), destroy: () => {} };
    window.PbCodeMirror = { create: () => view };
    const el = box(false);

    await mount(el);

    expect(view.focus).not.toHaveBeenCalled();
    expect(el.scrollIntoView).not.toHaveBeenCalled();
  });
});

// THE PANE OUTLIVES THE BOX. A new text, after an Apply or with another element selected, is a new
// box in the same pane, and the pane keeps the `data-dirty` the box before it set.
describe("a box mounted in a pane", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  function box(pane, text) {
    pane.innerHTML = `<form><div id="box-${text}"><textarea>${text}</textarea></div></form>`;

    return pane.querySelector("div");
  }

  async function mount(el) {
    const { PbCodeEditor } = await loader();
    const hook = Object.assign(Object.create(PbCodeEditor), { el });

    window.PbCodeMirror = { create: () => ({ destroy: () => {} }) };
    hook.mounted();

    return hook;
  }

  test("has nothing to apply until something is typed in it", async () => {
    const pane = document.createElement("div");
    pane.dataset.pane = "heex";
    document.body.appendChild(pane);

    const before = await mount(box(pane, "before"));
    const typed = pane.querySelector("textarea");
    typed.value = "after";
    typed.dispatchEvent(new Event("input", { bubbles: true }));
    expect(pane.dataset.dirty).toBe("true");

    // The server's answer to the apply: a box of its own for the new text.
    before.destroyed();
    await mount(box(pane, "after"));

    expect(pane.hasAttribute("data-dirty")).toBe(false);
  });
});

// AN EDITOR KIND'S CODE VIEW: a JSON box the holder writes in and applies with ⌘↵, a watcher's
// box that only reads, and the findings of a refused apply drawn as marks on their lines.
describe("a kind's code box", () => {
  let created;

  afterEach(() => {
    document.body.innerHTML = "";
  });

  function box(attrs = {}) {
    const pane = document.createElement("div");
    pane.dataset.pane = "kind-code";
    pane.innerHTML = `<form><div><textarea name="text">{"groups": []}</textarea></div></form>`;
    document.body.appendChild(pane);

    const el = pane.querySelector("div");
    el.dataset.language = "json";
    for (const [name, value] of Object.entries(attrs)) el.setAttribute(name, value);

    return el;
  }

  async function mount(el) {
    const { PbCodeEditor } = await loader();
    const hook = Object.assign(Object.create(PbCodeEditor), { el });

    created = [];
    window.PbCodeMirror = {
      create: (parent, doc, language, onChange, options) => {
        const view = fakeView(doc, onChange);
        created.push({ language, options, view });
        return view;
      },
      setMarks: vi.fn(),
    };

    hook.mounted();
    await new Promise((resolve) => setTimeout(resolve, 0));

    return hook;
  }

  function fakeView(doc, onChange) {
    const lines = () => doc.split("\n");

    return {
      state: {
        get doc() {
          return {
            toString: () => doc,
            get lines() {
              return lines().length;
            },
            line: (n) => {
              const from = lines().slice(0, n - 1).reduce((sum, text) => sum + text.length + 1, 0);
              return { from, to: from + lines()[n - 1].length };
            },
          };
        },
      },
      type(text) {
        doc = text;
        onChange(text);
      },
      dispatch: vi.fn(),
      focus: vi.fn(),
      destroy: () => {},
    };
  }

  test("the JSON language and the marks reach the editor", async () => {
    await mount(box({ "data-marks": '[{"line": 1, "message": "A bracket is missing."}]' }));

    expect(created[0].language).toBe("json");
    expect(created[0].options.marks).toEqual([{ line: 1, message: "A bracket is missing." }]);
    expect(created[0].options.readOnly).toBe(false);
  });

  test("a box with no marks attribute has none, and a broken one draws none", async () => {
    await mount(box());
    expect(created[0].options.marks).toBeUndefined();

    await mount(box({ "data-marks": "not json" }));
    expect(created[0].options.marks).toEqual([]);
  });

  test("the field's own completions reach the editor", async () => {
    await mount(box({ "data-completions": '[{"label": "input", "type": "variable"}]' }));

    expect(created[0].options.completions).toEqual([{ label: "input", type: "variable" }]);
  });

  test("a box with no completions, or broken ones, hands the editor none", async () => {
    await mount(box());
    expect(created[0].options.completions).toEqual([]);

    await mount(box({ "data-completions": "not json" }));
    expect(created[0].options.completions).toEqual([]);

    await mount(box({ "data-completions": '{"label": "input"}' }));
    expect(created[0].options.completions).toEqual([]);
  });

  test("a box whose language the server changed is drawn again in it, keeping the text typed", async () => {
    const destroy = vi.fn();
    const hook = await mount(box({ "data-completions": '[{"label": "input"}]' }));

    created[0].view.destroy = destroy;
    created[0].view.type("ok == 1");

    hook.el.dataset.language = "elixir";
    hook.el.dataset.completions = '[{"label": "Enum.count"}]';
    hook.updated();

    expect(destroy).toHaveBeenCalledOnce();
    expect(created).toHaveLength(2);
    expect(created[1].language).toBe("elixir");
    expect(created[1].options.completions).toEqual([{ label: "Enum.count" }]);
    expect(created[1].view.state.doc.toString()).toBe("ok == 1");
    expect(hook.el.querySelectorAll("[data-role='pb-cm']")).toHaveLength(1);

    hook.updated();
    expect(created).toHaveLength(2);
  });

  test("new findings for the same text are drawn and the text stays unapplied", async () => {
    const el = box({ "data-marks": "[]" });
    const hook = await mount(el);
    const pane = el.closest("[data-pane]");

    created[0].view.type('{"groups": [}');
    expect(pane.dataset.dirty).toBe("true");

    el.dataset.marks = '[{"line": 1, "message": "A closing bracket is missing."}]';
    hook.updated();

    expect(window.PbCodeMirror.setMarks).toHaveBeenCalledWith(created[0].view, [
      { line: 1, message: "A closing bracket is missing." },
    ]);
    expect(pane.dataset.dirty).toBe("true");
  });

  test("⌘↵ applies once, and again only after the server answered", async () => {
    const el = box({ "data-marks": "[]" });
    const hook = await mount(el);
    const form = el.closest("form");
    form.requestSubmit = vi.fn();

    created[0].view.type('{"groups": [1]}');
    created[0].options.onSubmit();
    created[0].options.onSubmit();

    expect(form.requestSubmit).toHaveBeenCalledTimes(1);

    hook.updated();
    created[0].options.onSubmit();

    expect(form.requestSubmit).toHaveBeenCalledTimes(2);
  });

  test("a read-only box tells the editor so, and never submits", async () => {
    const el = box({ "data-readonly": "true" });
    await mount(el);
    const form = el.closest("form");
    form.requestSubmit = vi.fn();

    expect(created[0].options.readOnly).toBe(true);

    el.closest("[data-pane]").setAttribute("data-dirty", "true");
    created[0].options.onSubmit();

    expect(form.requestSubmit).not.toHaveBeenCalled();
  });

  test("a box in no pane marks itself dirty, for the leave guard", async () => {
    const form = document.createElement("form");
    form.innerHTML = '<div data-language="json"><textarea>{}</textarea></div>';
    document.body.appendChild(form);
    const el = form.querySelector("div");

    await mount(el);
    created[0].view.type('{"a": 1}');

    expect(el.dataset.dirty).toBe("true");
  });

  test("a light box asks the editor for its light colours", async () => {
    await mount(box({ "data-theme": "light" }));

    expect(created[0].options.theme).toBe("light");
  });

  // LiveView sends a debounced field at once on the field's own `blur`, and the editor has the
  // focus instead of the textarea: the box passes it on when the focus leaves it.
  test("leaving the editor is the field's blur, moving inside it is not", async () => {
    const el = box();
    const hook = await mount(el);
    const textarea = el.querySelector("textarea");
    const content = document.createElement("div");
    const search = document.createElement("input");
    el.querySelector("[data-role='pb-cm']").append(content, search);

    const blurred = vi.fn();
    textarea.addEventListener("blur", blurred);

    const leave = (relatedTarget) =>
      content.dispatchEvent(new FocusEvent("focusout", { bubbles: true, relatedTarget }));

    leave(search);
    expect(blurred).not.toHaveBeenCalled();

    created[0].view.type('{"groups": [1]}');
    leave(document.body);
    expect(blurred).toHaveBeenCalledTimes(1);
    expect(textarea.value).toBe('{"groups": [1]}');

    // A plain box's own blur has already sent it.
    textarea.dispatchEvent(new FocusEvent("focusout", { bubbles: true }));
    expect(blurred).toHaveBeenCalledTimes(1);

    // What Escape on an admin window dispatches: the focus stays, the typing goes.
    content.dispatchEvent(new CustomEvent("focusout", { bubbles: true, detail: {} }));
    expect(blurred).toHaveBeenCalledTimes(2);

    hook.destroyed();
    leave(document.body);
    expect(blurred).toHaveBeenCalledTimes(2);
  });
});
