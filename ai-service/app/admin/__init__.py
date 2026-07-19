"""Firebase admin layer (F-007) — the pipeline's only door to Storage/Firestore.

An ``AdminStore`` protocol with two implementations: the real Firebase one
(server-side Admin SDK) and an in-memory one for local runs and tests. The
pipeline depends on the protocol, so the CV/search stack is exercisable end-to-end
without Firebase credentials.
"""
