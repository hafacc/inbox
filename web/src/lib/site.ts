import { SOURCE_URL } from "./project-links";

/** The deployed site's origin, with no trailing slash; link previews and search need absolute URLs. */
export const SITE_URL = "https://inbox.hafa.cc";

/** The app's name, as previews show it. */
export const SITE_NAME = "Inbox";

/** The product's tagline, which leads everywhere the app describes itself. */
export const SITE_TAGLINE = "Email & Todos";

/** What the app does, in one sentence. */
export const SITE_SUMMARY =
  "A Gmail client where you snooze, pin and mark mail done, on the web and Android.";

/** The tagline then the summary: the landing page's description and the manifest's. */
export const SITE_DESCRIPTION = `${SITE_TAGLINE}. ${SITE_SUMMARY}`;

/** What a page's head says about it, for search engines and link previews. */
export interface PageMeta {
  /** The page's path from the site root, with its trailing slash ("/" for the root). */
  path: string;
  /** The document title. */
  title: string;
  /** The search snippet and preview text. */
  description: string;
}

/** The landing page's head. */
export const HOME_META: PageMeta = {
  path: "/",
  title: `${SITE_NAME}: ${SITE_TAGLINE}`,
  description: SITE_DESCRIPTION,
};

/** The structured data search engines read about the app. */
export const SITE_JSON_LD = {
  "@context": "https://schema.org",
  "@type": "WebApplication",
  name: SITE_NAME,
  url: `${SITE_URL}/`,
  description: SITE_DESCRIPTION,
  applicationCategory: "CommunicationApplication",
  operatingSystem: "Web, Android",
  browserRequirements: "Requires JavaScript",
  isAccessibleForFree: true,
  offers: { "@type": "Offer", price: "0", priceCurrency: "USD" },
  sameAs: [SOURCE_URL],
} as const;
