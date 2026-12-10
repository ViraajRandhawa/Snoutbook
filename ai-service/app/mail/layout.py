"""The one layout every Snoutbook email uses, as HTML and as plain text.

Rules the markup keeps (mail apps, not browsers, read it):

- Tables and inline styles; ``<style>`` only adds dark mode, narrow screens and
  the web fonts, so a client that drops it still shows the light design.
- No conditional comments: Supabase renders its templates with Go's
  ``html/template``, which strips them. The 600 px column is a ``width``
  attribute (Outlook) overridden by CSS (everyone else).
- Colours are the app's (``site/style.css``); the logo is the one image, served
  from snoutbook.in, with the name beside it in text for blocked images.

Strings may hold Go template actions (``{{ .Token }}``): HTML escaping leaves
them alone.
"""

from __future__ import annotations

from collections.abc import Sequence
from dataclasses import dataclass
from html import escape
from textwrap import fill

SITE = "https://www.snoutbook.in"  # the apex redirects; images should not
LOGO = f"{SITE}/img/icon-192.png"
SUPPORT = "support@snoutbook.in"
TAGLINE = "A notebook for the dogs on your street."

PAPER, CARD, RULE = "#EDF0E4", "#F7F8F1", "#B9BFAA"
INK, MUTED, YELLOW = "#1E2944", "#586078", "#F5C542"
SERIF = "'Instrument Serif', Georgia, 'Times New Roman', serif"
SANS = (
    "'IBM Plex Sans', -apple-system, BlinkMacSystemFont, 'Segoe UI', Helvetica, Arial, sans-serif"
)
MONO = "'IBM Plex Mono', ui-monospace, Menlo, Consolas, monospace"


def _p(text: str, *, size: int = 16, cls: str = "ink", colour: str = INK, gap: int = 18) -> str:
    return (
        f'<p class="{cls}" style="margin:0 0 {gap}px;font-family:{SANS};font-size:{size}px;'
        f'line-height:1.6;color:{colour};">{escape(text)}</p>'
    )


def _table(rows: str, *, extra: str = "", cls: str = "", style: str = "") -> str:
    return (
        '<table role="presentation" border="0" cellpadding="0" cellspacing="0"'
        f"{extra}{f' class={chr(34)}{cls}{chr(34)}' if cls else ''}"
        f' style="border-collapse:separate;{style}">{rows}</table>'
    )


@dataclass(frozen=True)
class Para:
    body: str

    def html(self) -> str:
        return _p(self.body)

    def text(self) -> str:
        return fill(self.body, 72)


@dataclass(frozen=True)
class Button:
    label: str
    url: str
    fallback: bool = False  # also print the address, for when the button fails

    def html(self) -> str:
        url, label = escape(self.url), escape(self.label)
        out = _table(
            f'<tr><td class="btn" bgcolor="{YELLOW}" align="center" style="border-radius:28px;'
            f'background-color:{YELLOW};border:1.5px solid {INK};mso-padding-alt:15px 30px;">'
            f'<a href="{url}" target="_blank" style="display:inline-block;padding:15px 30px;'
            f"font-family:{SANS};font-size:16px;line-height:20px;font-weight:600;color:{INK};"
            f'text-decoration:none;border-radius:28px;"><span class="on-yellow" '
            f'style="color:{INK};">{label}</span></a></td></tr>',
            style="margin:8px 0 26px;",
        )
        return out

    def fallback_html(self) -> str:
        url = escape(self.url)
        return (
            f'<p class="muted" style="margin:0 0 20px;font-family:{SANS};font-size:13px;'
            f'line-height:1.6;color:{MUTED};">Button not working? Paste this into your '
            f'browser:<br><a class="muted" href="{url}" style="color:{MUTED};'
            f'word-break:break-all;">{url}</a></p>'
        )

    def text(self) -> str:
        return f"{self.label}:\n{self.url}"


@dataclass(frozen=True)
class Code:
    value: str

    def html(self) -> str:
        return _table(
            '<tr><td class="box" align="center" style="padding:20px 12px;background-color:'
            f'{PAPER};border:1px dashed {RULE};border-radius:4px;"><span class="ink" '
            f'style="font-family:{MONO};font-size:34px;line-height:40px;font-weight:500;'
            f'letter-spacing:6px;color:{INK};">{escape(self.value)}</span></td></tr>',
            extra=' width="100%"',
            style="width:100%;margin:6px 0 26px;",
        )

    def text(self) -> str:
        return f"    {self.value}"


@dataclass(frozen=True)
class Steps:
    heading: str
    items: Sequence[tuple[str, str]]

    def html(self) -> str:
        rows = "".join(
            '<tr><td class="rule" width="58" valign="top" style="width:58px;padding:18px 0;'
            f'border-top:1px solid {RULE};">'
            + _table(
                f'<tr><td class="num" width="40" height="40" align="center" valign="middle" '
                f'bgcolor="{YELLOW}" style="width:40px;height:40px;background-color:{YELLOW};'
                f"border-radius:20px;font-family:{MONO};font-size:13px;font-weight:500;"
                f'color:{INK};"><span class="on-yellow" style="color:{INK};">{n:02d}</span>'
                "</td></tr>"
            )
            + f'</td><td class="rule" valign="top" style="padding:16px 0 18px;border-top:1px solid '
            f'{RULE};"><p class="ink" style="margin:0 0 3px;font-family:{SERIF};font-size:25px;'
            f'line-height:1.15;color:{INK};">{escape(title)}</p>'
            + _p(body, size=15, cls="muted", colour=MUTED, gap=0)
            + "</td></tr>"
            for n, (title, body) in enumerate(self.items, 1)
        )
        return (
            f'<p class="muted" style="margin:10px 0 12px;font-family:{MONO};font-size:12px;'
            f'letter-spacing:1px;text-transform:uppercase;color:{MUTED};">{escape(self.heading)}'
            "</p>" + _table(rows, extra=' width="100%"', style="width:100%;margin:0 0 24px;")
        )

    def text(self) -> str:
        out = [self.heading.upper()]
        for n, (title, body) in enumerate(self.items, 1):
            out.append(
                f"{n}. {title}\n" + fill(body, 72, initial_indent="   ", subsequent_indent="   ")
            )
        return "\n\n".join(out)


@dataclass(frozen=True)
class Note:
    """A highlighted aside: a yellow edge on a paper box."""

    title: str
    body: str

    def html(self) -> str:
        return _table(
            f'<tr><td width="5" bgcolor="{YELLOW}" style="width:5px;background-color:{YELLOW};'
            'font-size:0;line-height:0;">&nbsp;</td><td class="box" style="padding:16px 20px;'
            f'background-color:{PAPER};"><p class="ink" style="margin:0 0 4px;font-family:{SANS};'
            f'font-size:15px;font-weight:600;color:{INK};">{escape(self.title)}</p>'
            + _p(self.body, size=15, cls="muted", colour=MUTED, gap=0)
            + "</td></tr>",
            extra=' width="100%"',
            style="width:100%;margin:0 0 26px;",
        )

    def text(self) -> str:
        return f"{self.title}\n{fill(self.body, 72)}"


@dataclass(frozen=True)
class SignOff:
    line: str

    def html(self) -> str:
        return (
            f'<p class="ink" style="margin:4px 0 0;font-family:{SERIF};font-style:italic;'
            f'font-size:23px;line-height:1.3;color:{INK};">{escape(self.line)}</p>'
        )

    def text(self) -> str:
        return self.line


Block = Para | Button | Code | Steps | Note | SignOff


@dataclass(frozen=True)
class Email:
    subject: str
    preheader: str  # the line the inbox shows after the subject
    label: str  # small caps above the title
    title: str
    blocks: Sequence[Block]
    why: str  # why this address got it
    footnote: str = ""  # safety line, under a rule inside the card


_FONTS = "".join(
    f"@font-face{{font-family:'{family}';font-style:{style};font-weight:{weight};"
    f"src:url({SITE}/fonts/{file}.woff2) format('woff2');}}"
    for family, style, weight, file in (
        ("Instrument Serif", "normal", 400, "InstrumentSerif-Regular"),
        ("Instrument Serif", "italic", 400, "InstrumentSerif-Italic"),
        ("IBM Plex Sans", "normal", 400, "IBMPlexSans-Regular"),
        ("IBM Plex Sans", "normal", 600, "IBMPlexSans-SemiBold"),
        ("IBM Plex Mono", "normal", 500, "IBMPlexMono-Medium"),
    )
)

# (selector, declarations) for dark mode; Outlook.com needs its own prefixes.
_DARK_TEXT = ((".ink", "#E6E9DB"), (".muted", "#9AA2B5"), (".on-yellow", INK))
_DARK_FILL = (
    (".bg", "background-color:#12161F"),
    (".card", "background-color:#1A2030;border-color:#2B3346"),
    (".box", "background-color:#12161F;border-color:#2B3346"),
)

_CSS = (
    _FONTS
    + ":root{color-scheme:light dark;supported-color-schemes:light dark;}"
    + "body{margin:0;padding:0;width:100%;-webkit-text-size-adjust:100%;}"
    + "a[x-apple-data-detectors]{color:inherit!important;text-decoration:none!important;}"
    + "@media (max-width:620px){.outer{padding:0!important;}.pad{padding-left:24px!important;"
    + "padding-right:24px!important;}.card{border-left:0!important;border-right:0!important;"
    + "border-radius:0!important;}.head{border-radius:0!important;}"
    + ".title{font-size:36px!important;}"
    + "}"
    + "@media (prefers-color-scheme:dark){"
    + "".join(f"{s}{{color:{c}!important;}}" for s, c in _DARK_TEXT)
    + "".join(f"{s}{{{d.replace(';', '!important;')}!important;}}" for s, d in _DARK_FILL)
    + ".rule{border-color:#2B3346!important;}}"
    + "".join(f"[data-ogsc] {s}{{color:{c}!important;}}" for s, c in _DARK_TEXT)
    + "".join(
        f"[data-ogsb] {s}{{{d.replace(';', '!important;')}!important;}}" for s, d in _DARK_FILL
    )
)


def html(mail: Email) -> str:
    link = f'class="muted" style="color:{MUTED};text-decoration:underline;"'
    small = f"font-family:{SANS};font-size:13px;line-height:1.7;color:{MUTED};"
    footnote = (
        f'<tr><td class="pad" style="padding:0 44px 32px;"><div class="rule" style="border-top:1px '
        f'solid {RULE};padding-top:18px;">'
        + _p(mail.footnote, size=13, cls="muted", colour=MUTED, gap=0)
        + "</div></td></tr>"
        if mail.footnote
        else ""
    )
    head = _table(
        '<tr><td width="56" valign="middle" style="width:56px;">'
        f'<img src="{LOGO}" width="56" height="56" alt="" style="display:block;border:0;'
        'width:56px;height:56px;border-radius:12px;"></td>'
        f'<td valign="middle" style="padding-left:10px;font-family:{SERIF};font-size:32px;'
        'line-height:36px;color:#F4F1DE;">Snoutbook</td>'
        "</tr>",
        extra=' width="100%"',
        style="width:100%;",
    )
    card = _table(
        f'<tr><td class="head pad" bgcolor="{INK}" style="background-color:{INK};'
        f'padding:16px 44px 16px 32px;border-radius:7px 7px 0 0;">{head}</td></tr>'
        f'<tr><td bgcolor="{YELLOW}" height="5" style="height:5px;background-color:{YELLOW};'
        'font-size:0;line-height:0;">&nbsp;</td></tr>'
        '<tr><td class="pad" style="padding:38px 44px 14px;">'
        f'<p class="muted" style="margin:0 0 12px;font-family:{MONO};font-size:12px;'
        f'letter-spacing:1.4px;text-transform:uppercase;color:{MUTED};">{escape(mail.label)}</p>'
        f'<h1 class="ink title" style="margin:0 0 20px;font-family:{SERIF};font-weight:400;'
        f'font-size:44px;line-height:1.05;color:{INK};">{escape(mail.title)}</h1>'
        + "".join(b.html() for b in mail.blocks)
        + "".join(b.fallback_html() for b in mail.blocks if isinstance(b, Button) and b.fallback)
        + "</td></tr>"
        + footnote
        + (
            '<tr><td height="14" style="height:14px;font-size:0;">&nbsp;</td></tr>'
            if not footnote
            else ""
        ),
        extra=f' width="100%" bgcolor="{CARD}"',
        cls="card",
        style=f"width:100%;background-color:{CARD};border:1px solid {RULE};border-radius:8px;",
    )
    footer = (
        f'<p class="ink" style="margin:0 0 8px;font-family:{SERIF};font-style:italic;'
        f'font-size:19px;color:{INK};">{TAGLINE}</p>'
        f'<p class="muted" style="margin:0 0 10px;{small}">'
        f'<a href="{SITE}/support" {link}>Support</a> &nbsp;&middot;&nbsp; '
        f'<a href="{SITE}/privacy" {link}>Privacy</a> &nbsp;&middot;&nbsp; '
        f'<a href="{SITE}" {link}>snoutbook.in</a></p>'
        f'<p class="muted" style="margin:0;{small}">{escape(mail.why)}<br>'
        f'Need a hand? Write to <a href="mailto:{SUPPORT}" {link}>{SUPPORT}</a>.</p>'
    )
    column = _table(
        f"<tr><td>{card}</td></tr>"
        f'<tr><td class="pad" align="center" style="padding:26px 32px 34px;">{footer}</td></tr>',
        extra=' width="600" align="center"',
        style="width:100%;max-width:600px;margin:0 auto;",
    )
    # Padding after the preheader keeps the body's first words out of the inbox line.
    hidden = escape(mail.preheader) + "&#847;&zwnj;&nbsp;" * 90
    return (
        '<!DOCTYPE html>\n<html lang="en" dir="ltr">\n<head>\n<meta charset="utf-8">\n'
        '<meta name="viewport" content="width=device-width, initial-scale=1">\n'
        '<meta name="x-apple-disable-message-reformatting">\n'
        '<meta name="color-scheme" content="light dark">\n'
        '<meta name="supported-color-schemes" content="light dark">\n'
        f"<title>{escape(mail.title)}</title>\n<style>{_CSS}</style>\n</head>\n"
        f'<body class="bg" style="margin:0;padding:0;background-color:{PAPER};">\n'
        f'<div style="display:none;max-height:0;overflow:hidden;mso-hide:all;font-size:1px;'
        f'line-height:1px;color:{PAPER};opacity:0;">{hidden}</div>\n'
        + _table(
            f'<tr><td class="outer" align="center" style="padding:28px 14px 0;">{column}</td></tr>',
            extra=f' width="100%" bgcolor="{PAPER}"',
            cls="bg",
            style=f"width:100%;background-color:{PAPER};",
        )
        + "\n</body>\n</html>\n"
    )


def text(mail: Email) -> str:
    parts = ["SNOUTBOOK", mail.title, *(b.text() for b in mail.blocks)]
    if mail.footnote:
        parts.append(fill(mail.footnote, 72))
    parts.append(
        f"--\n{TAGLINE}\n{fill(mail.why, 72)}\n"
        f"Support: {SITE}/support ({SUPPORT})\nPrivacy: {SITE}/privacy"
    )
    return "\n\n".join(parts) + "\n"
