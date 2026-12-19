from __future__ import annotations

from app.mail import layout
from app.mail.messages import account_deleted


def test_account_deleted_email_renders_html_and_text() -> None:
    mail = account_deleted("asha@example.com")
    html = layout.html(mail)
    text = layout.text(mail)
    assert "deleted" in mail.subject.lower()
    assert "asha@example.com" in html
    assert "asha@example.com" in text
    assert "privacy@snoutbook.in" in text
    assert "Your account is deleted." in html
