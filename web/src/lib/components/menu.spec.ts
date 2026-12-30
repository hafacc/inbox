import { describe, expect, test } from "bun:test";
import { JSDOM } from "jsdom";
import { menuItem, menuItemTall, moveMenuFocus } from "./menu";

// one window for every test: making a window is slow.
const dom = new JSDOM("<!doctype html><body></body>");
const document = dom.window.document;

function menuOf(html: string) {
  document.body.innerHTML = `<div id="menu">${html}</div>`;
  const menu = document.getElementById("menu") as HTMLElement;
  const press = (key: string) => {
    const event = new dom.window.KeyboardEvent("keydown", {
      key,
      cancelable: true,
    });
    return { taken: moveMenuFocus(event, menu), event };
  };
  const focused = () => document.activeElement?.id ?? null;
  return { press, focused };
}

const ROWS = `
  <button id="a" role="menuitem">A</button>
  <button id="b" role="menuitem" disabled>B</button>
  <button id="c" data-menu-row>C</button>
  <button id="d" role="menuitemradio">D</button>
  <button id="other">Not a row</button>`;

describe("moveMenuFocus", () => {
  test("Down from outside the rows goes to the first, Up to the last", () => {
    const down = menuOf(ROWS);
    down.press("ArrowDown");
    expect(down.focused()).toBe("a");
    const up = menuOf(ROWS);
    up.press("ArrowUp");
    expect(up.focused()).toBe("d");
  });

  test("the arrows step over disabled rows and wrap at the ends", () => {
    const { press, focused } = menuOf(ROWS);
    press("ArrowDown");
    press("ArrowDown");
    expect(focused()).toBe("c");
    press("ArrowDown");
    press("ArrowDown");
    expect(focused()).toBe("a");
    press("ArrowUp");
    expect(focused()).toBe("d");
  });

  test("Home and End go to the first and last rows", () => {
    const { press, focused } = menuOf(ROWS);
    press("End");
    expect(focused()).toBe("d");
    press("Home");
    expect(focused()).toBe("a");
  });

  test("a key it takes is kept from the page; others pass", () => {
    const { press } = menuOf(ROWS);
    const arrow = press("ArrowDown");
    expect(arrow.taken).toBe(true);
    expect(arrow.event.defaultPrevented).toBe(true);
    const letter = press("x");
    expect(letter.taken).toBe(false);
    expect(letter.event.defaultPrevented).toBe(false);
  });

  test("a menu without rows takes no key", () => {
    const { press } = menuOf(`<p>Nothing</p>`);
    expect(press("ArrowDown").taken).toBe(false);
  });
});

describe("menu rows", () => {
  test("give a 48px tap on touch and at phone width", () => {
    expect(menuItem).toContain("pointer-coarse:h-12");
    expect(menuItem).toContain("max-sm:h-12");
    expect(menuItemTall).toContain("min-h-12");
  });
});
