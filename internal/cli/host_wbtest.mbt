///|
async test "metadata is live for reads and renewed between chunks" {
  let dir = @fs.tmpdir(prefix="lookup")
  defer @fs.remove(dir, recursive=true)
  let file = dir + "/sample"
  let cache = FileProbes::new()
  let conversion : Purpose = ConvertName(absolute=false)
  assert_true(cache.kind(file, conversion) is (MissingLeaf | CheckParent))
  @fs.write_text(file, "present")
  assert_true(cache.kind(file, ReadInput) is Found(Regular))
  assert_true(cache.kind(file, ReadMode) is Found(Regular))
  cache.reset()
  assert_true(cache.kind(file, conversion) is Found(Regular))
  @fs.remove(file)
  cache.reset()
  assert_true(cache.kind(file, conversion) is (MissingLeaf | CheckParent))
}

///|
test "all users selects the common folder independent of flag order" {
  for flag in ["-DA", "-AD", "--allusers"] {
    let args = if flag == "--allusers" { [flag, "--desktop"] } else { [flag] }
    assert_true(parse(args).input is Folder(Fixed(25)))
  }
  assert_true(parse(["-AO"]).input is Folder(Fixed(46)))
  assert_true(parse(["-AP"]).input is Folder(Fixed(23)))
  assert_true(parse(["-AF5"]).input is Folder(Numeric("5")))
  assert_true(parse(["-H"]).input is Folder(Profiles))
}

///|
test "candidate components are bounded DOS names" {
  assert_true(simple_dos("readme.TXT"))
  assert_false(simple_dos("has name"))
  assert_false(simple_dos("a.b.c"))
  assert_eq(dos_part("Program Files", 6), "PROGRA")
  assert_eq(dos_part("long file", 6), "LONGFI")
  assert_eq(dos_part("a+b", 6), "A_B")
  assert_eq(dos_part("text", 3), "TEX")
  assert_eq(dos_part("Résumé", 6), "RSUM")
  assert_eq(dos_part("你好moonbit", 6), "MOONBI")
  assert_eq(dos_part("abc😀xyz", 6), "ABCXYZ")
  assert_eq(dos_part("测试目录", 6), "")
  assert_eq(dos_tag("测试目录.txt"), "F3FD")
  assert_eq(dos_tag("aé.doc"), "E885")
  assert_eq(dos_tag("a.txt7"), "B720")
  assert_eq(dos_tag("hello long number 5.txt"), "C90E")
}

///|
async test "directory snapshots never infer aliases, suffix case or link types" {
  let dir = @fs.tmpdir(prefix="siblings")
  defer @fs.remove(dir, recursive=true)
  let empty = DirectoryNames::read(dir)
  assert_true(empty.unchanged("tool"))
  for
    name in [
      "tool.exe", "long name.ext.ExE", "hidden.mbt.LNK", ".config", "Long Name.txt",
      "exact.mbt", "exact.mbt.exe",
    ] {
    @fs.write_text(dir + "/" + name, "")
  }
  let listing = DirectoryNames::read(dir)
  assert_true(listing.unchanged(".config"))
  assert_true(listing.unchanged("exact.mbt"))
  assert_true(listing.unchanged("missing.mbt"))
  for
    name in [
      "tool", "LONGNA~1", "LONG NAME.ext", "hidden.mbt", "café", "long name.", "name with space ",
    ] {
    assert_false(listing.unchanged(name))
  }
  @fs.write_text(dir + "/中文.exe", "")
  assert_false(DirectoryNames::read(dir).unchanged("missing.mbt"))
}

///|
async test "partial listings prove hits but never misses" {
  let dir = @fs.tmpdir(prefix="partial")
  defer @fs.remove(dir, recursive=true)
  for leaf in ["one.mbt", "two.mbt", "six.mbt"] {
    @fs.write_text(dir + "/" + leaf, "")
  }
  let partial = DirectoryNames::read(dir, budget=24)
  let hits = ["one.mbt", "two.mbt", "six.mbt"].filter(s => partial.unchanged(s))
  assert_eq(hits.length(), 1)
  assert_false(partial.unchanged("missing.mbt"))
  assert_false(DirectoryNames::read(dir, budget=0).unchanged("missing.mbt"))
}

///|
async test "spelling requests and directory identity expire at a read boundary" {
  let root = @fs.tmpdir(prefix="modes")
  defer @fs.remove(root, recursive=true)
  let path = root + "/dir"
  @fs.mkdir(path)
  let cache = FileProbes::new()
  let first = cache.mode_directory(path)
  assert_true(first is Some(_))
  cache.remember(ShortName(path), "example")
  assert_true(cache.spellings.get(LongName(path)) is None)
  @fs.remove(path)
  cache.reset()
  assert_true(cache.mode_directory(path) is None)
  assert_true(cache.spellings.is_empty())
}
