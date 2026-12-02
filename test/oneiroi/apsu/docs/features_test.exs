defmodule Oneiroi.Apsu.Docs.FeaturesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Oneiroi.Apsu.Docs.Features
  alias Oneiroi.Apsu.Policies.SpecFeatures

  @rows [
    %{id: "F1", feature: "Chat, streamed", today: "built (brain#3)", system: "brain, client"},
    %{
      id: "F32c",
      feature: ~s(A "quoted" pipe | and a \\ backslash),
      today: "planned",
      system: "none yet"
    }
  ]

  describe "the YAML" do
    test "is written in the rows' order, keys ordered, values quoted" do
      yaml = Features.to_yaml(@rows)

      assert yaml =~ """
             features:
               - id: F1
                 feature: "Chat, streamed"
                 today: "built (brain#3)"
                 system: "brain, client"
               - id: F32c
                 feature: "A \\"quoted\\" pipe | and a \\\\ backslash"
             """
    end

    test "reads back as the rows it was written from" do
      assert Features.from_yaml(Features.to_yaml(@rows)) == {:ok, @rows}
    end

    test "is YAML: a full parser reads the repository's file as the subset reader does" do
      text = File.read!("design/features.yaml")
      {:ok, rows} = Features.from_yaml(text)
      {:ok, %{"features" => parsed}} = YamlElixir.read_from_string(text)

      assert Enum.map(parsed, &Map.new(&1, fn {k, v} -> {String.to_existing_atom(k), v} end)) ==
               rows
    end

    test "outside the subset is refused by its line" do
      assert Features.from_yaml("rows:\n") == {:error, 1, "the file opens with `features:`"}

      assert {:error, 3, _why} =
               Features.from_yaml(
                 ~s|features:\n  - id: F1\n    feature: plain: colon\n    today: "x"\n    system: "y"\n|
               )

      assert {:error, 3, "expected `    feature: ...` here (the keys go feature, today, system)"} =
               Features.from_yaml(
                 ~s|features:\n  - id: F1\n    today: "x"\n    feature: "x"\n    system: "y"\n|
               )

      assert {:error, 2, ~s|"G1" is not a feature id (F12, F32c)|} =
               Features.from_yaml(
                 ~s|features:\n  - id: G1\n    feature: "x"\n    today: "x"\n    system: "y"\n|
               )

      assert {:error, 3, ~s(the only escapes are \\\\ and \\")} =
               Features.from_yaml(
                 ~s|features:\n  - id: F1\n    feature: "a\\nb"\n    today: "x"\n    system: "y"\n|
               )
    end
  end

  describe "the table" do
    test "escapes a cell's pipe and reads it back" do
      table = Features.to_table(@rows)
      assert table =~ ~s(| F32c | A "quoted" pipe \\| and a \\ backslash | planned | none yet |)
      assert Features.from_table(table) == {:ok, @rows}
    end

    test "a row missing a cell is refused by its line" do
      table = Features.to_table(@rows) <> "\n| F2 | a feature | built |"
      assert Features.from_table(table) == {:error, 5, "the row has not four cells"}
    end

    test "the spec's table converts to the repository's YAML and renders back unchanged" do
      spec = File.read!("design/oneiroi-spec.md")
      {:ok, table, _start} = Features.table_in(spec)
      {:ok, rows} = Features.from_table(table)

      assert Features.to_yaml(rows) == File.read!("design/features.yaml")
      assert Features.render_into(spec, rows) == {:ok, spec}
    end
  end

  property "any row survives both round trips" do
    cell =
      string(:printable, min_length: 1)
      |> filter(&(not String.contains?(&1, ["\n", "\r"]) and String.trim(&1) == &1))

    check all(
            number <- positive_integer(),
            feature <- cell,
            today <- cell,
            system <- cell
          ) do
      rows = [%{id: "F#{number}", feature: feature, today: today, system: system}]
      assert Features.from_yaml(Features.to_yaml(rows)) == {:ok, rows}
      assert Features.from_table(Features.to_table(rows)) == {:ok, rows}
    end
  end

  describe "the spec_features check" do
    setup do
      dir = Path.join(System.tmp_dir!(), "oneiroi-features-#{System.unique_integer([:positive])}")
      File.mkdir_p!(dir)
      on_exit(fn -> File.rm_rf!(dir) end)
      {open, close} = Features.markers()
      spec = "# spec\n\n#{open} -->\n#{Features.to_table(@rows)}\n#{close}\n\nmore\n"
      File.write!(Path.join(dir, "oneiroi-spec.md"), spec)
      File.write!(Path.join(dir, "features.yaml"), Features.to_yaml(@rows))
      {:ok, dir: dir, scope: Path.join(dir, "features.yaml")}
    end

    test "is clean when the table is the one the rows render", %{scope: scope} do
      assert SpecFeatures.run(scope) == []
    end

    test "names the first line of the table that differs", %{dir: dir, scope: scope} do
      [first, second] = @rows
      File.write!(scope, Features.to_yaml([first, %{second | today: "built"}]))
      spec = Path.join(dir, "oneiroi-spec.md")

      assert SpecFeatures.run(scope) == [
               "#{spec}:7: spec_features: the feature table differs from design/features.yaml from here (edit the YAML, then mix oneiroi.spec)"
             ]
    end

    test "reports an id used twice", %{dir: dir, scope: scope} do
      twice = [hd(@rows), hd(@rows)]
      File.write!(scope, Features.to_yaml(twice))
      {:ok, spec} = Features.render_into(File.read!(Path.join(dir, "oneiroi-spec.md")), twice)
      File.write!(Path.join(dir, "oneiroi-spec.md"), spec)

      assert SpecFeatures.run(scope) == [
               "#{scope}: spec_features: F1 is the id of more than one row"
             ]
    end

    test "reports a YAML it cannot read by its line", %{scope: scope} do
      File.write!(scope, "features:\n  - id: F1\n")

      assert SpecFeatures.run(scope) == [
               "#{scope}:2: spec_features: an entry is an id and its feature, today and system"
             ]
    end

    test "reports a spec without the markers", %{dir: dir, scope: scope} do
      File.write!(Path.join(dir, "oneiroi-spec.md"), "# spec\n")

      assert SpecFeatures.run(scope) == [
               "#{Path.join(dir, "oneiroi-spec.md")}: spec_features: has no <!-- oneiroi:features ... --> line"
             ]
    end

    test "holds on this repository" do
      assert SpecFeatures.run("design/features.yaml") == []
    end
  end
end
