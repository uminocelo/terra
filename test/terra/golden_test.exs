defmodule Terra.GoldenTest do
  use ExUnit.Case, async: true

  alias Terra.Test
  alias Terra.View

  setup do
    dir =
      Path.join(System.tmp_dir!(), "terra-golden-#{System.unique_integer([:positive])}")

    File.mkdir_p!(dir)
    fixture = Path.join(dir, "hello.txt")
    File.write!(fixture, "Hello\nWorld\n")
    on_exit(fn -> File.rm_rf!(dir) end)
    %{fixture: fixture, dir: dir}
  end

  test "assert_golden passes when the frame matches the fixture", %{fixture: fixture} do
    assert :ok = Test.assert_golden("Hello\nWorld", fixture)
  end

  test "assert_golden fails with a readable line diff on mismatch", %{fixture: fixture} do
    assert_raise ExUnit.AssertionError, ~r/golden mismatch/, fn ->
      Test.assert_golden("Hello\nMars", fixture)
    end

    error =
      assert_raise ExUnit.AssertionError, fn ->
        Test.assert_golden("Hello\nMars", fixture)
      end

    assert error.message =~ "- World"
    assert error.message =~ "+ Mars"
  end

  test "diff_frames marks only changed lines" do
    diff = Test.diff_frames("a\nb\nc", "a\nB\nc")
    assert diff =~ "  a"
    assert diff =~ "- b"
    assert diff =~ "+ B"
    assert diff =~ "  c"
  end

  test "assert_golden renders a view before comparing", %{fixture: fixture} do
    view = View.vstack([View.text("Hello"), View.text("World")])
    assert :ok = Test.assert_golden(view, fixture, width: 10, height: 2)
  end

  test "missing fixture explains how to create it", %{dir: dir} do
    missing = Path.join(dir, "missing.txt")

    error =
      assert_raise ExUnit.AssertionError, fn ->
        Test.assert_golden("x", missing)
      end

    assert error.message =~ "golden fixture missing"
    assert error.message =~ "TERRA_UPDATE_GOLDENS=1"
  end
end
