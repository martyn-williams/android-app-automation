"""Tests for recognizing selected routes across Google Maps UI versions."""

from appautomation.apps.google_maps import Google


class FakeElement:
    def __init__(self, description):
        self.info = {"contentDescription": description}


class FakeDevice:
    def __init__(self, descriptions):
        self.descriptions = descriptions

    def __call__(self, **selector):
        prefix = selector["descriptionStartsWith"]
        return [
            element for element in self.descriptions
            if element.info["contentDescription"].startswith(prefix)
        ]


class FakeResource:
    def __init__(self, descriptions):
        self.dev = FakeDevice(descriptions)


def test_current_driving_mode_with_duration_is_a_valid_selected_route():
    route = FakeElement("Driving mode: 8 hr 21")

    assert Google._selected_route(FakeResource([route])) is route


def test_driving_mode_without_duration_is_not_a_valid_selected_route():
    invalid = FakeElement("Driving mode: No route")

    assert Google._selected_route(FakeResource([invalid])) is None


def test_legacy_selected_route_remains_supported():
    route = FakeElement("Selected route: 8 hr 21 min")

    assert Google._selected_route(FakeResource([route])) is route
