"""What each email says. Supabase Auth's six (rendered into
``supabase/templates`` by ``build``), and the welcome and the Android waitlist
email, which berry sends itself (``app.admin.supa.welcome``)."""

from __future__ import annotations

from app.mail.layout import SITE, SUPPORT, Button, Code, Email, Note, Para, SignOff, Steps

_TO_YOU = "Sent to {{ .Email }} because of a request on your Snoutbook account."
# mailer_otp_exp is 3600 s on the project.
_ONCE = "The link works once and expires in an hour."


def _link(kind: str) -> str:
    # The token sits in the fragment, so no server log sees it (site/account-link.js).
    return "{{ .SiteURL }}/account-link#token_hash={{ .TokenHash }}&type=" + kind


AUTH: dict[str, Email] = {
    "confirmation": Email(
        subject="Confirm your email for Snoutbook",
        preheader="One tap and your account is ready. The link expires in an hour.",
        label="New account",
        title="Confirm your email.",
        blocks=(
            Para(
                "You're one step from your Snoutbook account. Open the page below and type your "
                "password to finish."
            ),
            Button("Confirm email address", _link("signup"), fallback=True),
            Para(_ONCE),
        ),
        footnote=(
            "Didn't create a Snoutbook account? Ignore this email. The address stays unconfirmed."
        ),
        why="Sent to {{ .Email }} because this address was used to sign up for Snoutbook.",
    ),
    "recovery": Email(
        subject="Reset your Snoutbook password",
        preheader="Choose a new password. The link expires in an hour.",
        label="Your account",
        title="Choose a new password.",
        blocks=(
            Para("Someone, hopefully you, asked to reset the password for this account."),
            Button("Set a new password", _link("recovery"), fallback=True),
            Para(_ONCE + " Then go back to the app and sign in."),
        ),
        footnote="Didn't ask for this? Ignore this email. Your password stays as it is.",
        why=_TO_YOU,
    ),
    "magic_link": Email(
        subject="Your Snoutbook sign-in link",
        preheader="Get back into your account. The link expires in an hour.",
        label="Your account",
        title="Back into your account.",
        blocks=(
            Para("Open the page below, set a password, then sign in on the app with it."),
            Button("Open my account", _link("magiclink"), fallback=True),
            Para(_ONCE),
        ),
        footnote="Didn't ask for this? Ignore this email. Nobody gets in without the link.",
        why=_TO_YOU,
    ),
    "email_change": Email(
        subject="Confirm your new email for Snoutbook",
        preheader="Confirm the change of address on your account.",
        label="Your account",
        title="Confirm your new email.",
        blocks=(
            Para(
                "A change of address was asked for on your account, from {{ .Email }} to {{ "
                ".NewEmail }}."
            ),
            Button("Confirm the change", _link("email_change"), fallback=True),
            Para(_ONCE + " If both addresses got this email, open the link in each."),
        ),
        footnote="Didn't ask for this? Don't open the link, change your password, and tell us.",
        why="Sent because of a change of email address on a Snoutbook account.",
    ),
    "invite": Email(
        subject="You're invited to Snoutbook",
        preheader="A notebook for the dogs on your street. Set a password to join.",
        label="Invitation",
        title="Come meet the dogs.",
        blocks=(
            Para(
                "You've been invited to Snoutbook, where every dog on the street gets a page and "
                "the neighbours keep it."
            ),
            Button("Accept the invitation", _link("invite"), fallback=True),
            Para(_ONCE),
        ),
        footnote="Not expecting this? Ignore this email.",
        why="Sent to {{ .Email }} because someone at Snoutbook invited this address.",
    ),
    "reauthentication": Email(
        subject="{{ .Token }} is your Snoutbook code",
        preheader="Your verification code. It expires in an hour.",
        label="Verification",
        title="Your code.",
        blocks=(
            Para("Type this in Snoutbook to confirm it's you."),
            Code("{{ .Token }}"),
            Para("It expires in an hour. We will never ask you to send it to anyone."),
        ),
        footnote="Didn't ask for a code? Change your password.",
        why=_TO_YOU,
    ),
}


def welcome(to: str) -> Email:
    return Email(
        subject="Welcome to Snoutbook",
        preheader="Point your phone at a street dog to find their page. Here's how to start.",
        label="Welcome",
        title="You're in the book.",
        blocks=(
            Para(
                "Snoutbook is a notebook for the dogs on your street. A dog gets a page, and "
                "anyone who meets them can find it. Your account is ready."
            ),
            Steps(
                "How it works",
                (
                    ("Point", "Open the camera on a dog. It spots them for you."),
                    ("Pick", "See the dogs that live nearby and tap the one you met."),
                    ("New dog?", "Two photos and a name, and they're in the book."),
                ),
            ),
            Note(
                "Kind to the dogs",
                "Street dogs show on the map inside a 100\u00a0m circle, never on an exact spot. "
                "Give them room, and don't follow or corner one for a photo.",
            ),
            Button("See how it works", f"{SITE}/#how"),
            SignOff("See you on the street."),
        ),
        why=f"Sent once to {to} because you made a Snoutbook account.",
    )


LEAVE = f"{SITE}/android#leave"
PRIVACY = "privacy@snoutbook.in"


def waitlist(to: str) -> Email:
    return Email(
        subject="You're on the Snoutbook Android beta list",
        preheader="When the test opens, we'll email this address a link to join it on Google Play.",
        label="Android beta",
        title="You're on the list.",
        blocks=(
            Para(
                "Thanks for signing up to test Snoutbook on Android. The test hasn't started "
                "yet. When it does, we'll email you the link to join. We only email you "
                "about the test."
            ),
            Steps(
                "What happens next",
                (
                    (
                        "Join",
                        "We email you a link. Open it on your phone and tap to become a tester.",
                    ),
                    (
                        "Install",
                        "Install Snoutbook from Google Play, signed in with this Google account.",
                    ),
                    (
                        "Keep it",
                        "Keep the app installed for at least 14 days. Google needs that "
                        "before Snoutbook can go on the Play Store.",
                    ),
                ),
            ),
            Para(
                f"Changed your mind? Remove this address on the page below, or write to {PRIVACY}."
            ),
            Button("Remove me from the list", LEAVE, fallback=True),
            SignOff("See you on the street."),
        ),
        footnote=(
            "Didn't sign up? Someone typed this address on snoutbook.in. Remove it with the "
            "button above and nothing more is sent."
        ),
        why=f"Sent once to {to} because this address joined the Snoutbook Android beta list.",
    )


def play_invite(to: str, url: str) -> Email:
    """The opt-in link for the Play closed test, to an address on the waitlist."""
    return Email(
        subject="The Snoutbook Android test is open",
        preheader='Open this on your Android phone and tap "Become a tester" on Google Play.',
        label="Android beta",
        title="The test is open.",
        blocks=(
            Para(
                "You signed up to test Snoutbook on Android, and this address is now on the "
                "test's list. Joining takes a minute."
            ),
            Steps(
                "How to join",
                (
                    ("Open", "Open this email on your Android phone and tap the button below."),
                    (
                        "Join",
                        'Google Play opens the test\'s page. Tap "Become a tester".',
                    ),
                    (
                        "Install",
                        "Install Snoutbook from Google Play. Use the same Google account as "
                        "this email address.",
                    ),
                    (
                        "Keep it",
                        "Keep the app installed for at least 14 days. Google needs that "
                        "before Snoutbook can go on the Play Store.",
                    ),
                ),
            ),
            Button("Join the test on Google Play", url, fallback=True),
            Note(
                "If Play says you can't join",
                "Your phone is signed in to Play with a different Google account. Switch to "
                f"this one in Play, or write to {SUPPORT} with the address you use.",
            ),
            Para(
                f"Changed your mind? Remove this address on the page below, or write to {PRIVACY}."
            ),
            Button("Remove me from the list", LEAVE, fallback=True),
            SignOff("See you on the street."),
        ),
        footnote=(
            "Didn't sign up? Someone typed this address on snoutbook.in. Remove it with the "
            "button above and nothing more is sent."
        ),
        why=f"Sent once to {to} because this address is on the Snoutbook Android beta list.",
    )


def account_deleted(to: str) -> Email:
    """Confirmation sent once after a user deletes their Snoutbook account."""
    return Email(
        subject="Your Snoutbook account has been deleted",
        preheader="All of your account data has been removed from Snoutbook.",
        label="Your account",
        title="Your account is deleted.",
        blocks=(
            Para(
                "This confirms your Snoutbook account and personal data have been deleted. "
                "Your profile, sign-in details, saved settings, points, and notification "
                "tokens are gone."
            ),
            Note(
                "What stays",
                "Dogs you added stay in the notebook without your name, and comments you "
                "wrote no longer show your name. If you ever want to join again, you can "
                "sign up fresh at any time.",
            ),
            Para(f"Questions or didn't ask for this? Write to {PRIVACY} or {SUPPORT}."),
            SignOff("Thank you for looking out for the dogs."),
        ),
        why=f"Sent once to {to} to confirm deletion of your Snoutbook account.",
    )
