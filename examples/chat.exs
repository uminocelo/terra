# Multi-pane chat shell: sidebar, scrolling log, textarea prompt, streaming reply.
#
#     mix run examples/chat.exs
#
# Proves Terra 1.2: flex grow, viewport stick-to-bottom, textarea, {:stream,…},
# and cancel via port_kill. See guides/effects.md and the US-6 plan story.

Code.require_file("chat_app.exs", __DIR__)

Terra.run(Chat)
