/** whether the open thread's round reply buttons are on screen at phone width, so the undo pill keeps clear of them. */
class ReplyButtons {
  /** whether they are shown: a thread is open with them, not tucked away by a scroll */
  shown = $state(false);
}

/** the one record of the open thread's reply buttons. */
export const replyButtons = new ReplyButtons();
