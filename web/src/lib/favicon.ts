// The tab strip follows the system scheme, not the app's own light/dark setting. Browsers draw a
// favicon once per URL, so a media query inside one SVG goes stale when the scheme flips; a
// different URL per scheme makes them fetch and draw again.

/** The favicon URL for each system scheme. */
export interface SchemeIcons {
  /** Icon for a light system scheme. */
  light: string;
  /** Icon for a dark system scheme. */
  dark: string;
}

/** Points `link` at the icon for the scheme `dark` reports, now and on every change; returns a stop function. */
export function followSchemeFavicon(
  link: HTMLLinkElement,
  dark: MediaQueryList,
  icons: SchemeIcons,
): () => void {
  const apply = () => {
    const href = dark.matches ? icons.dark : icons.light;
    if (link.getAttribute("href") !== href) {
      link.setAttribute("href", href);
    }
  };
  apply();
  dark.addEventListener("change", apply);
  return () => dark.removeEventListener("change", apply);
}
