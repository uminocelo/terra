# Anchored context menu over a sidebar: m/Enter open, Esc dismiss, Enter select.
#
#     mix run examples/popup.exs
#
# Proves US-15: Widget.popup + View.overlay :anchor/:placement. See
# guides/composition.md and test/terra/popup_example_test.exs.

Code.require_file("popup_app.exs", __DIR__)

Terra.run(PopupDemo)
