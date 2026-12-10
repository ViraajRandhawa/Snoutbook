"""The emails: one layout, complete text parts, and committed Supabase templates
that match it."""

from __future__ import annotations

import re

import pytest

from app.mail import build, layout
from app.mail.messages import AUTH, welcome

ALL = {**AUTH, "welcome": welcome("a+<x>@example.com")}


def test_every_supabase_auth_email_is_covered() -> None:
    assert set(AUTH) == {
        "confirmation",
        "recovery",
        "magic_link",
        "email_change",
        "invite",
        "reauthentication",
    }


@pytest.mark.parametrize("name", AUTH)
def test_committed_template_is_current(name: str) -> None:
    committed = (build.TEMPLATES / f"{name}.html").read_text(encoding="utf-8")
    assert committed == layout.html(AUTH[name]), "run: python3 -m app.mail.build"


@pytest.mark.parametrize("name", ALL)
def test_layout_pieces(name: str) -> None:
    mail = ALL[name]
    html, text = layout.html(mail), layout.text(mail)
    assert layout.LOGO in html
    assert 'name="color-scheme"' in html and "prefers-color-scheme:dark" in html
    assert "/support" in html and "/privacy" in html
    assert "/support" in text and "/privacy" in text
    assert layout.escape(mail.preheader) in html
    assert not re.search(r"<\w", text.replace("<x>", "")), "the text part holds no markup"
    assert "<!--" not in html, "Go's html/template would strip it"
    assert len(html.encode()) < 100_000, "Gmail clips past 102 kB"
    assert html.count("{{") == len(re.findall(r"\{\{ \.\w+ \}\}", html))


@pytest.mark.parametrize(
    ("name", "kind"),
    [
        ("confirmation", "signup"),
        ("recovery", "recovery"),
        ("magic_link", "magiclink"),
        ("email_change", "email_change"),
        ("invite", "invite"),
    ],
)
def test_links_open_the_account_page(name: str, kind: str) -> None:
    link = "{{ .SiteURL }}/account-link#token_hash={{ .TokenHash }}&type=" + kind
    assert link in layout.text(AUTH[name])
    assert f'href="{layout.escape(link)}"' in layout.html(AUTH[name])


def test_address_is_escaped_in_html() -> None:
    html = layout.html(ALL["welcome"])
    assert "a+&lt;x&gt;@example.com" in html and "<x>" not in html


def test_patch_names_every_template() -> None:
    body = build.patch()
    assert body["smtp_sender_name"] == "Snoutbook"
    for name in AUTH:
        assert body[f"mailer_subjects_{name}"]
        assert body[f"mailer_templates_{name}_content"].startswith("<!DOCTYPE html>")
