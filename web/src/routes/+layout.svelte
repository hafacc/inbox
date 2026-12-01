<script lang="ts">
  import "@fontsource-variable/geist/wght.css";
  import "@fontsource-variable/geist-mono/wght.css";
  import "../app.css";
  import { onMount, type Snippet } from "svelte";
  import { asset } from "$app/paths";
  import { followSchemeFavicon } from "../lib/favicon";
  import { PwaState, setPwaState } from "../lib/pwa.svelte";
  import { setThemeState, ThemeState } from "../lib/theme.svelte";

  let { children }: { children: Snippet } = $props();

  setThemeState(new ThemeState());
  setPwaState(new PwaState());

  onMount(() => {
    const link = document.querySelector<HTMLLinkElement>('link[rel="icon"]');
    if (link) {
      return followSchemeFavicon(
        link,
        matchMedia("(prefers-color-scheme: dark)"),
        {
          light: asset("favicon-light.svg"),
          dark: asset("favicon-dark.svg"),
        },
      );
    }
  });
</script>

{@render children()}
