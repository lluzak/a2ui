# frozen_string_literal: true

require "fileutils"
require "tmpdir"

namespace :specification do
  UPSTREAM = "https://github.com/a2ui-project/a2ui.git"

  # The protocol versions this port supports, each with the directory upstream
  # keeps its Basic Catalog under (catalogs/basic/<dir>). A new one is vendored
  # by adding it here and running the task.
  VERSIONS = { "v0_9_1" => "v0_9_1", "v1_0" => "v1" }.freeze

  VENDORED = File.expand_path("data/specification", __dir__)

  desc "Refresh the vendored A2UI specification from upstream (rake specification:refresh[ref])"
  task :refresh, [ :ref ] do |_task, args|
    ref = args[:ref] || "main"

    Dir.mktmpdir do |tmp|
      clone_upstream(ref, tmp)

      # What we take from each version: the protocol schemas, and the Basic
      # Catalog with its few-shot examples. The docs, evals and conformance
      # tests stay upstream.
      sources = VERSIONS.flat_map do |version, catalog|
        [
          [ File.join(tmp, "specification", version, "json"), File.join(VENDORED, version, "json") ],
          [ File.join(tmp, "catalogs", "basic", catalog), File.join(VENDORED, version, "catalogs", "basic") ]
        ]
      end
      sources << [ File.join(tmp, "LICENSE"), File.join(VENDORED, "LICENSE") ]

      # Everything, or nothing: half a refresh is worse than none, and older
      # refs are laid out differently enough that this does happen.
      check(sources, ref, tmp)
      sources.each { |from, to| vendor(from, to) }
    end

    puts "\nRefreshed from #{ref}. Read `git diff data/specification` before committing:"
    system("git", "status", "--short", "data/specification")
  end

  # Fetch rather than clone --branch, which takes a branch or a tag but not a
  # commit. Pinning the vendored copy to a commit is worth the extra call.
  #
  # Rake mixes FileUtils into its DSL, so this is named away from cp/copy.
  def clone_upstream(ref, into)
    puts "Fetching #{UPSTREAM} at #{ref}"

    ok = system("git", "init", "--quiet", into) &&
      system("git", "-C", into, "remote", "add", "origin", UPSTREAM) &&
      system("git", "-C", into, "fetch", "--quiet", "--depth", "1", "origin", ref) &&
      system("git", "-C", into, "checkout", "--quiet", "FETCH_HEAD")

    abort "Could not fetch #{ref} from #{UPSTREAM}. Is it a branch, tag or commit that exists?" unless ok
  end

  def check(sources, ref, root)
    missing = sources.reject { |from, _| File.exist?(from) }
    return if missing.empty?

    abort <<~MESSAGE
      #{ref} does not have #{missing.map { |from, _| from.delete_prefix("#{root}/") }.join(", ")}.

      Older refs predate this layout - v0.9 has no v0_9_1 directory, for
      instance. Nothing has been copied.
    MESSAGE
  end

  def vendor(from, to)
    FileUtils.rm_rf(to)
    FileUtils.mkdir_p(File.dirname(to))
    FileUtils.cp_r(from, to)
    puts "  #{to.delete_prefix("#{__dir__}/")}"
  end
end
