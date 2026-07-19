"""Identification pipeline.

Real inference (detect → embed → search → re-rank → band; breed in parallel)
lands one stage at a time in F-008/F-009/F-010. Until then the shell serves
spec-shaped stubs behind ``STUB_PIPELINE`` (:mod:`app.pipeline.stub`), so the
app and the routes can be wired against a service that answers exactly the
api-spec schema (docs/03-ai/identification-pipeline.md).
"""
