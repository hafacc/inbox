<!-- @component The app mark: the open ring with the dot, as in the favicons, in the light or dark colors. -->
<script lang="ts">
  let { size = "w-7 h-7" }: { size?: string } = $props();
</script>

<svg
  viewBox="0 0 32 32"
  class={["logo shrink-0", size]}
  aria-hidden="true"
  xmlns="http://www.w3.org/2000/svg"
>
  <path
    d="M17.13,6.06 A10,10 0 1 1 6.28,13.67"
    fill="none"
    stroke-width="4"
    stroke-linecap="round"
  />
  <circle cx="10.26" cy="7.81" r="3.75" />
</svg>

<style>
  /* The mark's own colors, as static/favicon-light.svg and favicon-dark.svg, whatever the color theme. */
  .logo path {
    stroke: #2e6b4f;
  }
  .logo circle {
    fill: #c08a2e;
  }
  :global(.dark) .logo path {
    stroke: #7cc29e;
  }
  :global(.dark) .logo circle {
    fill: #e0b264;
  }
</style>
