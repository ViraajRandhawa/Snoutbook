"""Pipeline stages — detection, quality gate, embedding, breed, ranking.

Heavy model imports (torch / torchvision / timm) live inside the concrete
implementation constructors, never at module import time, so the test suite and
the FastAPI app import without loading weights (Coding Standards § Python
structure).
"""
