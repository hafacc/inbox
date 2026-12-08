import { createSubscriber, MediaQuery } from "svelte/reactivity";
import { isEditableTarget } from "./keyboard";

// A screen with no hover is a touch screen, where a focused field raises the on-screen keyboard.
const touch = new MediaQuery("hover: none");

/** The on-screen keyboard as the page sees it. */
class ScreenKeyboard {
  #followViewport = createSubscriber((update) => {
    const viewport = window.visualViewport;
    if (!viewport) return;
    viewport.addEventListener("resize", update);
    viewport.addEventListener("scroll", update);
    return () => {
      viewport.removeEventListener("resize", update);
      viewport.removeEventListener("scroll", update);
    };
  });

  #editing = $state(false);
  #followFocus = createSubscriber((update) => {
    const check = () => {
      // Focus moving between fields passes through the page's body.
      queueMicrotask(() => {
        this.#editing = isEditableTarget(document.activeElement);
        update();
      });
    };
    check();
    document.addEventListener("focusin", check);
    document.addEventListener("focusout", check);
    return () => {
      document.removeEventListener("focusin", check);
      document.removeEventListener("focusout", check);
    };
  });

  /**
   * How far the keyboard covers the bottom of the page, in px. iOS lays the keyboard over the page;
   * Android (`interactive-widget=resizes-content`) shrinks the page instead, so this stays 0.
   */
  get inset(): number {
    if (typeof window === "undefined") return 0;
    this.#followViewport();
    const viewport = window.visualViewport;
    if (!viewport) return 0;
    return Math.max(
      0,
      window.innerHeight - viewport.height - viewport.offsetTop,
    );
  }

  /** Whether a text field has focus on a touch screen, so the keyboard is up. */
  get typing(): boolean {
    if (typeof document === "undefined") return false;
    this.#followFocus();
    return this.#editing && touch.current;
  }
}

/** The app's one view of the on-screen keyboard. */
export const screenKeyboard = new ScreenKeyboard();
