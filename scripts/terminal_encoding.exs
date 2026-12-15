Code.require_file("../examples/counter_app.exs", __DIR__)

alias Terra.Terminal.TTY

true = TTY.terminal?()
:unicode = TTY.encoding()
{:ok, 0} = Terra.run(Counter)
:unicode = TTY.encoding()
IO.puts("TERRA_ENCODING_RESTORED")
