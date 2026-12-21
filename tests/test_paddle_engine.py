"""Tests for engine selection logs and PaddleOCR's global logging side effects."""

import logging
import sys
import types

import pytest

from appautomation.analysis import engines
from appautomation.analysis.engines import PaddleOcrEngine


def install_fake_paddle(monkeypatch, root_logger, initialization_error=None):
    paddleocr = types.ModuleType("paddleocr")

    def initialize(**kwargs):
        root_logger.setLevel(logging.WARNING)
        if initialization_error:
            raise initialization_error
        return object()

    def paddleocr_attribute(name):
        if name == "PaddleOCR":
            # Model the real import-time side effect: PaddleOCR sets the root
            # logger to WARNING while its module is loaded.
            root_logger.setLevel(logging.WARNING)
            return initialize
        raise AttributeError(name)

    paddleocr.__getattr__ = paddleocr_attribute
    ppocr = types.ModuleType("ppocr")
    ppocr.__path__ = []
    utils = types.ModuleType("ppocr.utils")
    utils.__path__ = []
    ppocr_logging = types.ModuleType("ppocr.utils.logging")
    paddle_logger = logging.Logger("test.paddleocr")
    paddle_logger.setLevel(logging.DEBUG)
    ppocr_logging.get_logger = lambda: paddle_logger
    monkeypatch.setitem(sys.modules, "paddleocr", paddleocr)
    monkeypatch.setitem(sys.modules, "ppocr", ppocr)
    monkeypatch.setitem(sys.modules, "ppocr.utils", utils)
    monkeypatch.setitem(sys.modules, "ppocr.utils.logging", ppocr_logging)
    return paddle_logger


def test_explicit_paddle_engine_logs_selection(caplog, monkeypatch):
    root_logger = logging.getLogger()
    old_root_level = root_logger.level
    try:
        root_logger.setLevel(logging.INFO)
        install_fake_paddle(monkeypatch, root_logger)
        caplog.set_level(logging.INFO, logger="appautomation.analysis.engines")

        engine = engines.create_engine("paddleocr", gpu=False)

        assert isinstance(engine, PaddleOcrEngine)
        assert (
            "appautomation.analysis.engines", logging.INFO, "Using OCR engine: paddleocr"
        ) in caplog.record_tuples
    finally:
        root_logger.setLevel(old_root_level)


@pytest.mark.parametrize("initialization_error", [None, RuntimeError("init failed")])
def test_paddle_initialization_restores_logging_levels(monkeypatch, initialization_error):
    root_logger = logging.getLogger()
    old_root_level = root_logger.level
    root_logger.setLevel(logging.INFO)
    paddle_logger = install_fake_paddle(monkeypatch, root_logger, initialization_error)
    old_paddle_level = paddle_logger.level
    try:
        if initialization_error:
            with pytest.raises(RuntimeError, match="init failed"):
                PaddleOcrEngine(gpu=False)
        else:
            PaddleOcrEngine(gpu=False)

        assert root_logger.level == logging.INFO
        assert paddle_logger.level == logging.DEBUG
    finally:
        root_logger.setLevel(old_root_level)
        paddle_logger.setLevel(old_paddle_level)


def test_paddle_read_restores_logging_levels(monkeypatch):
    root_logger = logging.getLogger()
    old_root_level = root_logger.level
    root_logger.setLevel(logging.INFO)
    paddle_logger = install_fake_paddle(monkeypatch, root_logger)
    old_paddle_level = paddle_logger.level
    try:
        engine = PaddleOcrEngine(gpu=False)

        class FakeReader:
            @staticmethod
            def ocr(image, cls):  # noqa: ARG004 - match PaddleOCR's call signature
                assert paddle_logger.level == logging.ERROR
                root_logger.setLevel(logging.WARNING)
                paddle_logger.setLevel(logging.WARNING)
                return [[(None, ("8 hr 21 min", 0.99))]]

        engine._reader = FakeReader()
        assert engine.read_lines(object()) == ["8 hr 21 min"]
        assert root_logger.level == logging.INFO
        assert paddle_logger.level == logging.DEBUG
    finally:
        root_logger.setLevel(old_root_level)
        paddle_logger.setLevel(old_paddle_level)
