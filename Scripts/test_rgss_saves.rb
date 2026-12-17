# Run the actual bundled preload against an isolated game and a save library.
require "tmpdir"
module System
  def self.data_directory
    ENV.fetch("YUME_TEST_SAVES")
  end
end
module Kernel
  def load_data(path); Marshal.load(File.binread(path)); end
  def save_data(obj, path); File.binwrite(path, Marshal.dump(obj)); end
end
preload = File.expand_path("../ThirdParty/BundledResources/Assets.bundle/Preload/windows_fs.rb", __dir__)
Dir.mktmpdir do |tmp|
  game = File.join(tmp, "game")
  saves = File.join(tmp, "saves")
  Dir.mkdir(game)
  Dir.mkdir(saves)
  ENV["YUME_TEST_SAVES"] = saves
  Dir.chdir(game) do
    load preload
    %w[rxdata rvdata rvdata2].each do |ext|
      name = "Save01." + ext
      File.open(name, "wb") { |f| f.write("slot") }
      raise unless File.exist?(name) && File.read(name) == "slot"
      raise unless File.binread(File.join(saves, name)) == "slot"
      raise if File._mkxp_orig_file(name)
      raise unless Dir["Save*." + ext] == [name] && Dir.glob("Save*." + ext) == [name]
      save_data([3, 9], name)
      raise unless load_data(name) == [3, 9]
      Dir.glob("*")
      raise if File._mkxp_orig_file(name)
      File.delete(name)
      raise if File.exist?(name)
    end
    raise unless MKXPSaveFS.path_for("Data/System.rvdata2") == "Data/System.rvdata2"
  end
ensure
  # The real preload prevents Dir.rmdir on the host-owned save root.
  # Release this temporary root before Dir.mktmpdir cleans up the fixture.
  ENV.delete("YUME_TEST_SAVES")
  MKXPSaveFS.instance_variable_set(:@mkxp_save_root_memo, nil) if defined?(MKXPSaveFS)
end
puts "RGSS save library checks passed."
