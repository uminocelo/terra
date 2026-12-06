defmodule Terra.PopupExampleTest do
  use ExUnit.Case, async: true

  @examples Path.expand("../../examples", __DIR__)

  setup_all do
    Code.require_file("popup_app.exs", @examples)
    :ok
  end

  test "frame shows sidebar items" do
    snapshot = Terra.Test.render(PopupDemo, width: 56, height: 14)

    assert snapshot =~ "moons"
    assert snapshot =~ "moon-a"
    assert snapshot =~ "m/Enter"
  end

  test "open → select → dismiss paths" do
    machine = Terra.Test.start(PopupDemo, width: 56, height: 14)

    assert Terra.Test.state(machine).menu_open? == false

    Terra.Test.send_keys(machine, "m")
    state = Terra.Test.state(machine)
    assert state.menu_open? == true
    assert state.menu_cursor == 0
    assert Terra.Test.render(machine) =~ "Actions"
    assert Terra.Test.render(machine) =~ "Rename"

    Terra.Test.send_keys(machine, [:down])
    assert Terra.Test.state(machine).menu_cursor == 1

    Terra.Test.send_keys(machine, [:enter])
    state = Terra.Test.state(machine)
    assert state.menu_open? == false
    assert state.log =~ "Archive → moon-a"

    Terra.Test.send_keys(machine, [:down])
    Terra.Test.send_keys(machine, [:enter])
    assert Terra.Test.state(machine).menu_open? == true
    assert Terra.Test.state(machine).selected == 1

    Terra.Test.send_keys(machine, [:esc])
    assert Terra.Test.state(machine).menu_open? == false

    Terra.Test.stop(machine)
  end
end
