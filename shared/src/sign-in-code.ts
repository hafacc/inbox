// The sign-in code a new-mail notification offers to copy. Only the server runs it, on the text the
// push carries, and sends what it finds as `signInCode`; the apps read that field from the push.

/** What a notification knows about a message: its subject and the start of its text. */
export type SignInCodeMessage = {
  /** message subject */
  subject: string;
  /** start of the message text, as the push carries it */
  text: string;
  /** whether the message is OpenPGP-encrypted */
  encrypted: boolean;
};

/** Most characters between a code and the nearest word that says it is one. */
export const MAX_CODE_GAP = 80;

/** Most characters between a code and a weak word ("sign in", "verify") when no strong word is present. */
export const MAX_WEAK_GAP = 20;

// JS's \b only knows ASCII letters, so words that may hold other letters get these instead.
const WORD_START = String.raw`(?<![\p{L}\p{N}_])`;
const WORD_END = String.raw`(?![\p{L}\p{N}_])`;

// Words that say on their own that a nearby string is a sign-in code, in several languages.
const STRONG_WORDS = new RegExp(
  `${WORD_START}(?:${[
    "codes?",
    "pass ?codes?",
    "verification",
    "one[- ]?time",
    "otp",
    "2fa",
    "mfa",
    "two[- ](?:factor|step)",
    "authenticat(?:ion|or)",
    "c[óo]digos?",
    "verificaci[óo]n",
    "verifica[çc][ãa]o",
    "v[ée]rification",
    "codice",
    "best[äa]tigungscode",
    "sicherheitscode",
    "verifizierungscode",
    "anmeldecode",
    "einmalcode",
    "zugangscode",
    "verificatiecode",
    "beveiligingscode",
    "inlogcode",
    "toegangscode",
    "kod(?:u|em)?",
    "код(?:а|ом|у)?",
  ].join("|")})${WORD_END}|${[
    "認証コード",
    "確認コード",
    "検証コード",
    "セキュリティコード",
    "ワンタイム(?:パスワード|コード)",
    "認証番号",
    "暗証番号",
    "验证码",
    "驗證碼",
    "校验码",
    "校驗碼",
    "动态(?:码|密码|口令)",
    "動態(?:碼|密碼)",
    "确认码",
    "確認碼",
    "一次性密码",
    "인증\\s?(?:번호|코드)",
    "보안\\s?코드",
    "확인\\s?코드",
    "일회용\\s?비밀번호",
  ].join("|")}`,
  "giu",
);

// "PIN" only in capitals, since "pin" is also an everyday word.
const PIN = new RegExp(`${WORD_START}PIN${WORD_END}`, "gu");

// Words that say a nearby string is a code only beside a strong word or close to the string, since
// "Sign in to …" ends most account mail.
const WEAK_WORDS =
  /\b(?:sign(?:ing)?[- ]?in|log(?:ging)?[- ]?in|login|signin|verif(?:y|ying|ied)|authenticate|confirmation\s+codes?)\b/gi;

// "Confirmation code", which is weak, hidden before looking for strong words.
const CONFIRMATION_CODES = /\bconfirmation\s+codes?\b/gi;

// "Code" in phrases where it isn't a sign-in code; hidden before looking for code words.
const OTHER_CODES = new RegExp(
  [
    String.raw`\b(?:promo(?:tion(?:al)?)?|discount|coupon|voucher|gift|referral|offer|zip|postal|post|area|country|dress|source|error|status|tracking|reference|booking|reservation|qr|bar)\s+codes?\b`,
    String.raw`\bcodes?\s+(?:review|of conduct|snippet|freeze|promo|postal|de r[ée]duction)${WORD_END}`,
    String.raw`${WORD_START}c[óo]digos?\s+(?:promocional|postal|de descuento|de desconto|de cup[óo]n|de barras|de reserva|qr)${WORD_END}`,
    String.raw`${WORD_START}codice\s+(?:sconto|promozionale|postale|fiscale|coupon)${WORD_END}`,
  ].join("|"),
  "giu",
);

// Words just before a number that make it something other than a code.
const LABELED_BEFORE =
  /\b(?:order|tracking|invoice|receipt|ticket|case|account|acct|card|ending(?: in)?|ends in|booking|reservation|itinerary|flight|trip|ride|payment(?: of)?|policy|reference|ref|address|pr|issue|room|suite|apt|unit|zip|phone|tel|fax|ext|call(?: me| us)?(?: at| on)?|id|no|number|version|model|serial|part|sku|item|total|balance|amount|you have|there are)\s*(?:no\.?|number|num|#|:|\.)?\s*#?\s*$/i;

// A place name just before a number, as in "near Seattle 98101" or "Seattle, WA 98101".
const PLACE_BEFORE =
  /(?:\b(?:near|in|from)\s+(?:[A-Z][a-z]+,?\s+){1,3}|,\s*[A-Z]{2}\s+)$/;

// A street name just after a number, as in "1600 Amphitheatre Parkway".
const STREET_AFTER =
  /^\s+(?:[A-Z][a-z]+\s+){1,3}(?:Street|St|Avenue|Ave|Road|Rd|Boulevard|Blvd|Drive|Dr|Lane|Ln|Way|Parkway|Pkwy|Court|Ct|Place|Pl|Highway|Hwy|Terrace|Circle)\b/;

// A booking reference: words just before a letters-and-digits string.
const BOOKING_BEFORE =
  /\bconfirmation(?:\s+(?:code|number|no\.?))?\s*[:#]?\s*$/i;

// Units, currencies, clock words and counted things just after a number.
const UNIT_AFTER =
  /^\s?(?:%|(?:usd|eur|gbp|dollars?|euros?|points|pts|miles|minutes?|mins?|hours?|hrs?|seconds?|secs?|days?|am|pm|gb|mb|kb|unread|new|visitors?|views?|likes?|followers?|messages?|emails?|items?|people|users?|members?|times|results?|votes?|comments?|notifications?|downloads?|subscribers?|customers?)\b)/i;

// A number with a short unit or ordinal stuck to it, such as "30th" or "100gb".
const SUFFIXED_NUMBER = /^\d+(?:st|nd|rd|th|am|pm|px|gb|mb|kb|km|kg|ms|hz)$/i;

const CURRENCY = "$€£¥";
const ARMOR = "-----BEGIN PGP MESSAGE-----";

function isDigit(char: string | undefined): boolean {
  return char !== undefined && char >= "0" && char <= "9";
}

function isLetter(char: string | undefined): boolean {
  return (
    char !== undefined &&
    ((char >= "a" && char <= "z") || (char >= "A" && char <= "Z"))
  );
}

function isAlphanumeric(char: string | undefined): boolean {
  return isDigit(char) || isLetter(char);
}

/** A run of ASCII letters and digits: where it starts and ends in the text. */
type Run = { start: number; end: number };

function runsOf(text: string): Run[] {
  const runs: Run[] = [];
  let index = 0;
  while (index < text.length) {
    if (isAlphanumeric(text[index])) {
      const start = index;
      while (isAlphanumeric(text[index])) index++;
      runs.push({ start, end: index });
    } else {
      index++;
    }
  }
  return runs;
}

/**
 * Whether the characters around `start`..`end` leave it standing alone: not inside an address,
 * link, decimal, time, date, phone number or price.
 */
function standsAlone(
  text: string,
  start: number,
  end: number,
  digitsOnly: boolean,
): boolean {
  const before = text[start - 1];
  const beforeThat = text[start - 2];
  const after = text[end];
  const afterThat = text[end + 1];
  if (before !== undefined && "@/#=&?+_\\".includes(before)) return false;
  if (after !== undefined && "@_/\\".includes(after)) return false;
  if (
    before !== undefined &&
    ((".,-".includes(before) && isAlphanumeric(beforeThat)) ||
      (before === ":" && isDigit(beforeThat)))
  ) {
    return false;
  }
  if (
    after !== undefined &&
    ".,:-".includes(after) &&
    isAlphanumeric(afterThat)
  ) {
    return false;
  }
  if (digitsOnly && before === " " && isDigit(beforeThat)) return false;
  if (digitsOnly && after === " " && isDigit(afterThat)) return false;
  const lead = text.slice(Math.max(0, start - 2), start);
  if ([...lead].some((char) => CURRENCY.includes(char))) return false;
  return true;
}

/** Whether a single run can be a code: 4–8 digits, or letters and digits with one case. */
function codeShaped(run: string): boolean {
  if (run.length < 4 || run.length > 8) return false;
  const letters = [...run].filter(isLetter).join("");
  if (letters === "") {
    const value = Number(run);
    return !(run.length === 4 && value >= 1900 && value <= 2099);
  } else {
    return (
      [...run].some(isDigit) &&
      (letters === letters.toUpperCase() ||
        letters === letters.toLowerCase()) &&
      !SUFFIXED_NUMBER.test(run)
    );
  }
}

/** A possible code: where it sits in the text and its characters without a separator. */
type Candidate = { start: number; end: number; code: string };

function candidatesOf(text: string): Candidate[] {
  const runs = runsOf(text);
  const candidates: Candidate[] = [];
  for (let index = 0; index < runs.length; index++) {
    const run = runs[index]!;
    const word = text.slice(run.start, run.end);
    const next = runs[index + 1];
    const separator = text[run.end];
    if (
      next !== undefined &&
      next.start === run.end + 1 &&
      (separator === "-" || separator === " ")
    ) {
      const nextWord = text.slice(next.start, next.end);
      const halves = /^\d{3,4}$/.test(word) && /^\d{3,4}$/.test(nextWord);
      if (
        halves &&
        word.length === nextWord.length &&
        standsAlone(text, run.start, next.end, true)
      ) {
        candidates.push({
          start: run.start,
          end: next.end,
          code: word + nextWord,
        });
        index++;
        continue;
      }
    }
    const digitsOnly = /^\d+$/.test(word);
    if (codeShaped(word) && standsAlone(text, run.start, run.end, digitsOnly)) {
      candidates.push({ start: run.start, end: run.end, code: word });
    }
  }
  return candidates;
}

/** Whether the words around a candidate say it is something other than a code. */
function labeledOtherwise(text: string, candidate: Candidate): boolean {
  const before = text.slice(Math.max(0, candidate.start - 40), candidate.start);
  const after = text.slice(candidate.end, candidate.end + 40);
  const mixed = /[A-Za-z]/.test(candidate.code);
  return (
    LABELED_BEFORE.test(before) ||
    UNIT_AFTER.test(after) ||
    (mixed && BOOKING_BEFORE.test(before)) ||
    (!mixed && (PLACE_BEFORE.test(before) || STREET_AFTER.test(after)))
  );
}

/** Where a word sits in the text. */
type Span = { start: number; end: number };

function spansOf(text: string, pattern: RegExp): Span[] {
  return [...text.matchAll(pattern)].map((match) => ({
    start: match.index,
    end: match.index + match[0].length,
  }));
}

/** Characters between a candidate and the nearest of `words`; Infinity when there are none. */
function gapTo(candidate: Candidate, words: Span[]): number {
  return Math.min(
    ...words.map((word) =>
      Math.max(0, word.start - candidate.end, candidate.start - word.end),
    ),
  );
}

/**
 * The sign-in or verification code a message carries, without any separator, or null when it
 * carries none.
 *
 * Deterministic and cheap: it reads only the subject and the text a notification already has. A
 * code is 4–8 ASCII digits (also as two equal halves split by a hyphen or a space, "123-456" or
 * "1234 5678"), or 4–8 ASCII letters and digits in one case with at least one digit, standing
 * alone, within {@link MAX_CODE_GAP} characters of a strong word that says it's a code ("code",
 * "passcode", "verification", "one-time", "OTP", "2FA", "PIN", "two-factor", "código", "codice",
 * "Bestätigungscode", "verificatiecode", "код", "認証コード", "验证码", "인증번호", …). Weak words
 * ("sign in", "log in", "login", "verify", "confirmation code") count too, but alone only within
 * {@link MAX_WEAK_GAP} characters. The nearest one wins, the earlier on a tie. Years, prices,
 * numbers with units or counted things, parts of phone numbers, times, dates and decimals, numbers
 * labeled as an order, account, payment, trip, reference or the like, zip codes and street
 * numbers, and promo, zip or booking codes don't count. Encrypted mail never offers one.
 *
 * @example signInCode({ subject: "Your code", text: "Use 482 910 to sign in.", encrypted: false }) // "482910"
 */
export function signInCode(message: SignInCodeMessage): string | null {
  if (message.encrypted || message.text.includes(ARMOR)) return null;
  const text = `${message.subject}\n${message.text}`;
  const masked = text.replace(OTHER_CODES, (found) => " ".repeat(found.length));
  const strongText = masked.replace(CONFIRMATION_CODES, (found) =>
    " ".repeat(found.length),
  );
  const strong = [
    ...spansOf(strongText, STRONG_WORDS),
    ...spansOf(strongText, PIN),
  ];
  const weak = spansOf(masked, WEAK_WORDS);
  if (strong.length === 0 && weak.length === 0) return null;
  let best: { code: string; gap: number } | null = null;
  for (const candidate of candidatesOf(text)) {
    if (
      [...strong, ...weak].some(
        (word) => word.start < candidate.end && candidate.start < word.end,
      ) ||
      labeledOtherwise(text, candidate)
    ) {
      continue;
    }
    const weakGap = gapTo(candidate, weak);
    const gap =
      strong.length > 0
        ? Math.min(gapTo(candidate, strong), weakGap)
        : weakGap <= MAX_WEAK_GAP
          ? weakGap
          : Number.POSITIVE_INFINITY;
    if (gap <= MAX_CODE_GAP && (best === null || gap < best.gap)) {
      best = { code: candidate.code, gap };
    }
  }
  return best?.code ?? null;
}
