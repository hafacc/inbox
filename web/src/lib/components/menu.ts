/**
 * the one look every menu shares, floating by its button or risen as a phone's bottom sheet: the
 * snooze and send menus, the label menu, a thread's More menu, the account menu, the From menu,
 * the composer's photo and link menus, search and recipient suggestions, and the phone's More
 * sheet.
 *
 * A floating menu is a `menuPanel` placed by `menuSide`, 8px off its button; inside, `menuHeading`
 * names a part, `menuItem` rows (`menuItemTall` for two lines) hold a `menuIcon`, the words and a
 * `menuHint`, and `menuDivider` splits parts. Rows are 40px, and 48px on touch and at phone width,
 * where a menu is a sheet and its rows take a larger type.
 *
 * ```svelte
 * <div role="menu" class={[menuPanel, "w-64", menuSide(above)]}>
 *   <div class={menuHeading}>Snooze until</div>
 *   <button role="menuitem" class={menuItem}>
 *     <Clock class={menuIcon} aria-hidden="true" />
 *     <span class="flex-1 min-w-0 truncate">Tomorrow</span>
 *     <span class={menuHint}>08:00</span>
 *   </button>
 * </div>
 * ```
 */
export const menuPanel =
  "rounded-raised bg-surface-raised shadow-pop animate-rise p-2";

/** place a floating menu 8px above or below its button. */
export function menuSide(above: boolean): string {
  return above ? "bottom-full mb-2" : "top-full mt-2";
}

/** a menu's small heading over its rows, its text lined up with theirs. */
export const menuHeading =
  "h-8 shrink-0 flex items-center px-3 text-[13px] font-semibold text-text-secondary";

// what every row shares: its inset, gap, colors and hover and focus tint.
const ROW =
  "w-full shrink-0 flex items-center gap-3 px-3 text-sm text-left text-text outline-none transition-colors hover:bg-menu-hover focus-visible:bg-menu-hover active:bg-menu-hover disabled:hover:bg-transparent max-sm:gap-4 max-sm:text-[15px]";

/** a one-line menu row: a pill 40px tall, 48px on touch and at phone width. */
export const menuItem = `${ROW} h-10 pointer-coarse:h-12 max-sm:h-12 rounded-full`;

/** a menu row of two lines (a name over an address): at least 48px tall, its corners less round. */
export const menuItemTall = `${ROW} min-h-12 py-1.5 rounded-2xl`;

/** the tint of the row the arrow keys or pointer are on. */
export const menuHighlight = "bg-menu-hover";

/** a row's leading icon's size, for an icon in a color of its own. */
export const menuIconSize = "w-[18px] h-[18px] shrink-0";

/** a row's leading icon. */
export const menuIcon = `${menuIconSize} text-text-secondary`;

/** a row's trailing note, such as a time or a key. */
export const menuHint = "shrink-0 text-[13px] text-text-secondary tabular-nums";

/** the line between a menu's parts. */
export const menuDivider = "my-1 h-px shrink-0 border-0 bg-menu-divider";

/**
 * move focus through a menu's rows with the arrow keys, Home and End, wrapping at the ends; from
 * outside the rows, Down goes to the first and Up to the last. Returns whether it took the key.
 */
export function moveMenuFocus(
  event: KeyboardEvent,
  menu: HTMLElement,
): boolean {
  const rows = [
    ...menu.querySelectorAll<HTMLElement>(
      "[role^=menuitem]:not(:disabled), [data-menu-row]:not(:disabled)",
    ),
  ];
  if (rows.length === 0) return false;
  const at = rows.indexOf(menu.ownerDocument.activeElement as HTMLElement);
  let next: number;
  if (event.key === "ArrowDown") next = at < 0 ? 0 : (at + 1) % rows.length;
  else if (event.key === "ArrowUp") {
    next = at < 0 ? rows.length - 1 : (at - 1 + rows.length) % rows.length;
  } else if (event.key === "Home") next = 0;
  else if (event.key === "End") next = rows.length - 1;
  else return false;
  event.preventDefault();
  event.stopPropagation();
  rows[next]?.focus();
  return true;
}
