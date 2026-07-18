"""Server-side Firebase access (Admin SDK).

The service is the *only* writer of ``embedding*``, ``quality``, and
``breedEstimate`` fields (docs/02-architecture/security.md#the-trust-boundary),
and the only reader of Storage photos for indexing. That access is centralised
in :mod:`app.firebase.admin`, which lazy-imports ``firebase_admin`` so the
stub/dev service and its tests never load the SDK or its native deps.
"""
