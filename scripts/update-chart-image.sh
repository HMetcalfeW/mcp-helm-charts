#!/usr/bin/env bash
# Move the pin <repository>:<tag>@<digest> to a newer patch or minor tag in every chart that uses it:
# the pinned images, appVersion, chart versions, library pins and locks, changelogs, README rows,
# release notes and generated files. Works on a copy of ROOT and moves the result in only when it is
# complete; on a refusal or a failure ROOT is left as it was. Makes no network request and does not
# verify the tag or digest. Prints each remaining mention of an old version, and each comment line it
# moved to the new image as a source, for a person to check.
# <tag> has the pinned tag's shape and is newer: the same leading "v" or none, and the same suffix or none,
# with a higher X.Y.Z. A suffix that is the number of a rebuild, -r<N> with N from 1, may be any N, but the
# pin and <tag> both have one; a higher N of the pinned X.Y.Z is newer too. appVersion is X.Y.Z, without
# -r<N>. A suffix that is the date of a build, -<yyyy-mm-dd>, may be any date, but the pin and <tag> both
# have one; the date alone never makes a tag newer.
# The same refusal prints the same text every time: its caller posts each distinct one once.
# Usage: scripts/update-chart-image.sh <repository> <tag> <digest> [ROOT]   (ROOT defaults to .)
set -euo pipefail

for tool in ruby git; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    hint="it ships with macOS; on Debian and Ubuntu run 'apt install ${tool}'"
    echo "update-chart-image: ${tool} not found: ${hint}" >&2
    exit 1
  fi
done

scripts="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec ruby -Eutf-8:utf-8 -ryaml -rdate -rfileutils -ropen3 -rtmpdir - "$BASH" "$scripts" "$@" <<'RUBY'
# encoding: utf-8
SERVER = 'mcp-server'
LIBRARY = 'mcp-common'
HELM_REPOSITORY = 'mcp-helm-charts'
NOTES = 'docs/releases'
# all that is copied, changed and moved back
AREAS = ['charts', NOTES, 'README.md'].freeze
# the files that hold pins by hand; every other file that does is generated from one of them
SOURCES = %r{\Acharts/(?!#{LIBRARY}/)[^/]+/(?:Chart\.yaml|values\.yaml|(?:ci|tests)/[^/]+\.yaml)\z}
# an optional v, three numbers and an optional suffix
TAG = /\A(v?)(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(-[0-9A-Za-z][0-9A-Za-z._-]*)?\z/
# a suffix that is the number of a rebuild, -r<N>
REBUILD = /\A-r([1-9]\d{0,8})\z/
# a suffix that is the date of a build, -<yyyy-mm-dd>
DATE = /\A-\d{4}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12]\d|3[01])\z/
CHART_VERSION = /\A(\d+)\.(\d+)\.(\d+)\z/

BASH, SCRIPTS, *ARGS = ARGV

# directories whose names differ from run to run, and what a refusal calls them
HIDDEN = {}

def hide(path, as)
  names = File.exist?(path) ? [File.expand_path(path), File.realpath(path)] : []
  names << path.chomp('/') if path.start_with?('/') # as spelled: a doubled slash stays in messages
  names.each { |name| HIDDEN[name] = as unless ['', '/'].include?(name) }
end

# text without the paths of the temporary copy, ROOT and the temporary directory
def clean(text)
  text = text.dup.force_encoding('UTF-8').scrub
  HIDDEN.sort_by { |path, _| -path.length }.each do |path, as|
    text = as == '.' ? text.gsub("#{path}/", '').gsub(path, as) : text.gsub(%r{#{Regexp.escape(path)}(/[^\s:"'()]*)?}, as)
  end
  text
end

# what a tool printed, without the times and random names it may hold
def steady(text)
  text.dup.force_encoding('UTF-8').scrub
      .gsub(%r{(?:\d{4}[-/]\d\d[-/]\d\d[T ])?(?<!\d)\d\d:\d\d:\d\d(?:\.\d+)?(?:Z|[+-]\d\d:?\d\d)?}, '<time>')
      .gsub(/\b1[6-9]\d{8}(?:\.?\d+)?\b/, '<time>')
      .gsub(/\b\d+\.\d+(?:ns|µs|ms|s)\b/, '<time>')
      .gsub(/\btmpcharts-\d+/, 'tmpcharts')
      .gsub(/\b0x\h{6,}\b/, '0x?')
end

def refuse(reason)
  abort "update-chart-image: #{clean(reason)}: nothing changed"
end

# What the command printed; refuses when it fails.
def run(what, *command)
  out, err, status = Open3.capture3(*command)
  refuse("#{what} failed\n#{steady(out)}#{steady(err)}".rstrip) unless status.success?
  out
rescue Errno::ENOENT
  refuse("#{what}: #{command.first} not found")
end

def script(name, *args)
  run(name, BASH, File.join(SCRIPTS, name), *args)
end

def git(root, *args)
  run("git #{args.first}", 'git', '--no-optional-locks', '-C', root, *args)
end

def yaml(text, path)
  YAML.safe_load(text, permitted_classes: [Date, Time], aliases: true)
rescue ArgumentError, Psych::Exception => e
  refuse("#{path}: cannot be read as YAML: #{e.message}")
end

def dig(data, *keys)
  keys.reduce(data) { |node, key| node.is_a?(Hash) || (node.is_a?(Array) && key.is_a?(Integer)) ? node[key] : nil }
end

# [repository, tag, digest] of an image reference; a registry's port is not a tag
def split_image(ref)
  name, digest = ref.to_s.split('@', 2)
  repository, tag = name.to_s.match(%r{\A(.*?)(?::([^:/]*))?\z}).captures
  [repository, tag, digest]
end

# name => Chart.yaml and values.yaml of every chart under root
def load_charts(root)
  Dir.glob('charts/*/Chart.yaml', base: root).sort.each_with_object({}) do |path, all|
    name = path.split('/')[1]
    chart = yaml(File.read(File.join(root, path)), path)
    refuse("#{path}: name must be #{name}") unless dig(chart, 'name') == name
    values = "charts/#{name}/values.yaml"
    full = File.join(root, values)
    all[name] = { chart: chart, values: File.file?(full) ? yaml(File.read(full), values) : nil }
  end
end

# The one [tag, digest] that artifacthub.io/images of every chart naming the repository agrees on.
def current_pin(charts, repository)
  pins = charts.flat_map do |name, data|
    path = "charts/#{name}/Chart.yaml"
    list = yaml(dig(data[:chart], 'annotations', 'artifacthub.io/images').to_s, path)
    Array(list).map { |entry| split_image(dig(entry, 'image')) }
               .select { |found, _, _| found == repository }
               .map { |_, tag, digest| [tag, digest] }
  end.uniq
  refuse("#{repository} is not pinned by any chart") if pins.empty?
  if pins.size > 1
    refuse("#{repository} has two different pins: #{pins.map { |tag, digest| "#{tag}@#{digest}" }.join(' and ')}")
  end
  pins.first
end

# Every chart's values that name the repository must hold the same pin.
def check_values(charts, repository, pin)
  charts.each do |name, data|
    %w[image helmTest.image].each do |key|
      image = dig(data[:values], *key.split('.'))
      next unless dig(image, 'repository') == repository && dig(image, 'tag') != pin

      refuse("#{repository} has two different pins: charts/#{name}/values.yaml sets #{key}.tag to " \
             "#{image['tag'].inspect}, not #{pin}")
    end
  end
end

# [X, Y, Z, N] of a match of TAG, N being 0 without a rebuild number
def numbers(match)
  match.values_at(2, 3, 4).map(&:to_i) << REBUILD.match(match[5].to_s).to_a[1].to_i
end

# 'minor' or 'patch', after checking that the new tag is a later one of the same shape and major
def upstream_level(old_tag, new_tag)
  old = TAG.match(old_tag.to_s) or refuse("the pinned tag #{old_tag.inspect} is not a version this script reads")
  new = TAG.match(new_tag)
  # dates may differ, and so may rebuild numbers; every other suffix, and the lack of one, has to be the same
  suffix = lambda do |match|
    case match[5]
    when DATE then :date
    when REBUILD then :rebuild
    else match[5]
    end
  end
  unless new && new[1] == old[1] && suffix.call(new) == suffix.call(old)
    refuse("tag #{new_tag.inspect} does not have the shape of the pinned #{old_tag.inspect}")
  end
  from, to = [old, new].map { |match| numbers(match) }
  refuse("#{new_tag} is not newer than #{old_tag}") unless (to <=> from).positive?
  refuse("#{new_tag} is a new major version after #{old_tag}: a person has to move it") unless to[0] == from[0]
  to[1] == from[1] ? 'patch' : 'minor'
end

def next_version(version, level, path)
  match = CHART_VERSION.match(version.to_s) or refuse("#{path}: version #{version.inspect} is not x.y.z")
  major, minor, patch = match.captures.map(&:to_i)
  level == 'minor' ? "#{major}.#{minor + 1}.0" : "#{major}.#{minor}.#{patch + 1}"
end

# text with the one match of pattern replaced by what the block returns
def sub_once(text, pattern, path, what)
  count = text.scan(pattern).size
  refuse("#{path}: found #{count} of #{what}, not one") unless count == 1
  text.sub(pattern) { yield Regexp.last_match }
end

# Replaces the value of `key:`, keeping its indent, quotes and comment.
def set_value(text, key, old, new, path)
  pattern = /^(#{key}:[ \t]*)(["']?)#{Regexp.escape(old)}\2([ \t]*(?:#.*)?)$/
  sub_once(text, pattern, path, "#{key.lstrip} #{old}") { |m| "#{m[1]}#{m[2]}#{new}#{m[2]}#{m[3]}" }
end

def set_dependency(text, old, new, path)
  block = /^dependencies:[ \t]*\n(?:(?:[ \t-].*)?\n)*/
  sub_once(text, block, path, 'a dependencies list') do |m|
    set_value(m[0], '[ \t]+(?:- )?version', old, new, path)
  end
end

# The block of artifacthub.io/changes: its key line, then every deeper or blank line.
CHANGES = %r{^([ \t]+)artifacthub\.io/changes:[ \t]*\|[-+]?[ \t]*\n(?:(?:\1[ \t]+\S.*|[ \t]*)\n)*}

def set_changes(text, descriptions, path)
  text = sub_once(text, CHANGES, path, 'an artifacthub.io/changes block') do |m|
    entries = descriptions.map do |description|
      "#{m[1]}  - kind: changed\n#{m[1]}    description: #{description}\n"
    end
    trailing = m[0][/(?:^[ \t]*\n)*\z/]
    "#{m[1]}artifacthub.io/changes: |\n#{entries.join}#{trailing}"
  end
  text.gsub(%r{^[ \t]+artifacthub\.io/containsSecurityUpdates:.*\n}, '')
end

# the numbers of the lines of a Markdown text under a heading that starts with "Upgrading"
def upgrade_notes(lines)
  depth = nil
  fence = false
  lines.each.with_index(1).with_object([]) do |(line, at), found|
    fence = !fence if line =~ /\A[ \t]*(```|~~~)/
    level = !fence && line[/\A#+(?= )/]
    if level
      depth = nil if depth && level.length <= depth
      depth ||= level.length if line =~ /\A#+ +upgrad/i
    end
    found << at if depth
  end
end

# a version number that is not part of a longer one
def mention(number)
  /(?<![\d.])#{Regexp.escape(number)}(?!\.?\d)/
end

[Dir.tmpdir, ENV['TMPDIR'].to_s].each { |path| hide(path, '<tmp>') }

begin
  usage = 'usage: update-chart-image.sh <repository> <tag> <digest> [ROOT]'
  abort usage unless [3, 4].include?(ARGS.size)
  repository, new_tag, new_digest, root = ARGS
  root ||= '.'
  hide(root, '.')
  unless repository =~ /\A[^\s@`]+\z/ && split_image(repository).compact == [repository]
    refuse("#{repository.inspect} is not an image repository, without tag or digest")
  end
  refuse("digest #{new_digest.inspect} must be sha256: and 64 lower-case hex digits") unless
    new_digest =~ /\Asha256:[0-9a-f]{64}\z/

  refuse("#{root}: not a directory") unless File.directory?(root)
  refuse("#{root}: not the top of a git work tree") unless git(root, 'rev-parse', '--show-prefix').strip.empty?
  dirty = git(root, 'status', '--porcelain', '--untracked-files=all', '--', *AREAS)
  refuse("uncommitted changes:\n#{dirty.rstrip}") unless dirty.empty?

  charts = load_charts(root)
  [SERVER, LIBRARY].each { |name| refuse("charts/#{name}/Chart.yaml: missing") unless charts[name] }
  old_tag, old_digest = current_pin(charts, repository)
  refuse("the pin of #{repository} has no sha256 digest") unless old_digest.to_s =~ /\Asha256:[0-9a-f]{64}\z/
  level = upstream_level(old_tag, new_tag)
  refuse("#{new_digest} is the digest already pinned") if new_digest == old_digest
  old_pin = "#{old_tag}@#{old_digest}"
  new_pin = "#{new_tag}@#{new_digest}"
  check_values(charts, repository, old_pin)

  # the charts whose own server image this is, and whether the default helm test image is
  owners = charts.keys.select { |name| name != LIBRARY && dig(charts[name][:values], 'image', 'repository') == repository }
  tests = dig(charts[SERVER][:values], 'helmTest', 'image', 'repository') == repository

  # The upstream repository the release notes link: the first GitHub source that is not this one.
  home = dig(charts[LIBRARY][:chart], 'home').to_s
  upstream = owners.flat_map { |name| Array(charts[name][:chart]['sources']) }
                   .find { |url| url.to_s.start_with?('https://github.com/') && url != home }
  # a helm test image that no chart runs as its server has no upstream to link
  unless upstream || (owners.empty? && tests)
    refuse("no chart of the server #{repository} names its upstream repository in sources")
  end
  refuse('charts/mcp-common/Chart.yaml: no home') unless home.start_with?('https://github.com/')

  Dir.mktmpdir('update-chart-image.') do |work|
    hide(work, '.')
    tracked = git(root, 'ls-files', '-z', '--', *AREAS).split("\0")
    tracked.each do |path|
      from = File.join(root, path)
      to = File.join(work, path)
      FileUtils.mkdir_p(File.dirname(to))
      next File.symlink(File.readlink(from), to) if File.symlink?(from)

      FileUtils.cp(from, to)
      File.chmod(File.stat(to).mode | 0o200, to) # a read-only file fails when the result moves in
    end
    in_work = ->(path) { File.join(work, path) }
    read = ->(path) { File.read(in_work.call(path)) }
    write = ->(path, text) { File.write(in_work.call(path), text) }
    files = tracked.reject { |path| File.symlink?(in_work.call(path)) }
    changed = -> { files.reject { |path| File.binread(in_work.call(path)) == File.binread(File.join(root, path)) } }
    shared = ->(*args) { script('sync-shared-chart-files.sh', *args, in_work.call('charts')) }

    # a tree out of step would have the sync below move charts this update does not touch
    shared.call('--check')

    # A full reference states the tag wherever it is, outside comments, and whatever digest it gives;
    # a registry before the repository is the chart's image.registry. The library's files are not edited:
    # the sync writes its values. A comment may give the digest alone, as the source of a claim: it moves,
    # and so does the tag wherever the same block of comment lines names <repository>:<old tag>, or the
    # block would pair the old tag with the new digest. Both are listed to be checked.
    noted = []
    registry = %r{(?:(?:localhost|[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+)(?::\d+)?/|[A-Za-z0-9-]+:\d+/)?}
    start = %r{(?<![\w./:-])}
    reference = /#{start}(#{registry}#{Regexp.escape(repository)}:)#{Regexp.escape(old_tag)}@(sha256:[0-9A-Za-z]*)/
    pin = /#{start}#{Regexp.escape(old_pin)}/
    bare = /(?<!@)#{Regexp.escape(old_digest)}/
    # the tag named with no digest of its own, and not the start of a longer tag
    tagged = /#{start}(#{registry}#{Regexp.escape(repository)}:)#{Regexp.escape(old_tag)}(?![\w@-]|\.\w)/
    files.grep(%r{\Acharts/(?!#{LIBRARY}/)}).each do |path|
      text = read.call(path)
      next unless text.include?(old_tag) || text.include?(old_digest)

      blocks = text.lines.chunk { |line| !(line =~ /\A[ \t]*#/).nil? }
      lines = blocks.flat_map do |comment, block|
        sourced = comment && path =~ SOURCES && block.any? { |line| line =~ bare }
        block.map do |line|
          line = line.gsub(reference) do
            found, name, digest = Regexp.last_match.to_a
            next "#{name}#{new_pin}" if digest == old_digest

            comment ? found : "#{name}#{new_tag}@#{digest}"
          end
          line = line.gsub(pin) { new_pin } if path =~ SOURCES
          if sourced && line =~ Regexp.union(bare, tagged)
            line = line.gsub(bare) { new_digest }.gsub(tagged) { "#{Regexp.last_match(1)}#{new_tag}" }
            noted << [path, line]
          end
          line
        end
      end
      write.call(path, lines.join)
    end
    shared.call

    hex = old_digest.split(':').last
    left = files.select { |path| File.binread(in_work.call(path)).include?(hex) && path.start_with?('charts/') }
    refuse("the old digest is still in #{left.join(', ')}, where this script does not replace it") unless left.empty?

    # which charts move: the ones with a changed file, and all of them when the defaults changed
    touched = changed.call
    library_moves = touched.include?("charts/#{SERVER}/values.yaml")
    moved = charts.keys.select do |name|
      touched.any? { |path| path.start_with?("charts/#{name}/") } ||
        (library_moves && (name == LIBRARY || Array(charts[name][:chart]['dependencies']).any? { |d| d['name'] == LIBRARY }))
    end

    releases = moved.map do |name|
      path = "charts/#{name}/Chart.yaml"
      step = owners.include?(name) || (name == LIBRARY && library_moves) ? level : 'patch'
      old = charts[name][:chart]['version'].to_s
      new = next_version(old, step, path)
      notes = "#{NOTES}/#{name}-#{new}.md"
      refuse("#{notes} already exists") if File.exist?(File.join(root, notes)) || File.symlink?(File.join(root, notes))
      [name, { old: old, new: new, notes: notes }]
    end.to_h
    library = releases[LIBRARY]

    version_of = lambda do |tag|
      match = TAG.match(tag)
      "#{match[1]}#{match[2]}.#{match[3]}.#{match[4]}"
    end

    from_ref = "#{repository}:#{old_tag}"
    to_ref = "#{repository}:#{new_tag}"
    rebuildable = REBUILD.match?(TAG.match(old_tag)[5].to_s)
    # the new tag is a higher N of the same X.Y.Z
    rebuilt = version_of.call(old_tag) == version_of.call(new_tag)
    releases.each do |name, release|
      path = "charts/#{name}/Chart.yaml"
      chart = charts[name][:chart]
      server = owners.include?(name)
      test = library_moves && tests && name != LIBRARY
      presets = touched.grep(%r{\Acharts/#{name}/presets/([^/]+)\.yaml\z}) { Regexp.last_match(1) }
      # whether a file of the chart's own holds the pin, rather than only the library's defaults
      own = touched.any? { |file| file.start_with?("charts/#{name}/") }
      release.merge!(server: server, test: test, presets: presets, own: own)

      changes = []
      if name == LIBRARY
        what = [('server' if owners.include?(SERVER)), ('helm test' if tests)].compact.join(' and ')
        changes << "The default #{what} image is updated from #{from_ref} to #{new_tag}, pinned by digest."
      else
        if server
          kind = name == SERVER ? 'default' : 'server'
          also = test ? ' The helm test pod uses it too.' : ''
          changes << "The #{kind} image is updated from #{from_ref} to #{new_tag}, pinned by digest.#{also}"
        elsif test
          changes << "The helm test image is updated from #{from_ref} to #{new_tag}. The server image is unchanged."
        end
        presets.each do |preset|
          changes << "The image of the #{preset} preset is updated from #{from_ref} to #{new_tag}, pinned by digest."
        end
      end
      changes << "Built on #{LIBRARY} #{library[:new]}, up from #{library[:old]}." if library && name != LIBRARY
      changes << "The pin of #{from_ref} is updated to #{new_tag}." if changes.empty?

      text = set_value(read.call(path), 'version', release[:old], release[:new], path)
      if server
        app = chart['appVersion'].to_s
        forms = { version_of.call(old_tag) => version_of.call(new_tag) }
        # a rebuild number is not part of the server's version, so appVersion never holds one
        forms[old_tag] = new_tag unless rebuildable
        refuse("#{path}: appVersion #{app.inspect} is not the version of #{old_tag}") unless forms[app]
        text = set_value(text, 'appVersion', app, forms[app], path)
      end
      if library && name != LIBRARY
        text = set_dependency(text, library[:old], library[:new], path)
      end
      text = set_changes(text, changes, path)
      after = yaml(text, path)
      wanted = [release[:new], (library[:new] if library && name != LIBRARY)]
      got = [after['version'], (dig(after, 'dependencies', 0, 'version') if library && name != LIBRARY)]
      refuse("#{path}: the versions could not be set") unless got == wanted
      write.call(path, text)
    end

    if library
      (releases.keys - [LIBRARY]).each do |name|
        run("helm dependency update of charts/#{name}",
            'helm', 'dependency', 'update', in_work.call("charts/#{name}"), '--skip-refresh')
        lock = "charts/#{name}/Chart.lock"
        locked = dig(yaml(read.call(lock), lock), 'dependencies', 0, 'version')
        refuse("#{lock}: helm did not lock #{LIBRARY} #{library[:new]}") unless locked == library[:new]
      end
    end

    # the chart table of the root README
    text = read.call('README.md')
    releases.each do |name, release|
      row = /^\| \[`#{Regexp.escape(name)}`\]\(.*\|[ \t]*$/
      text = sub_once(text, row, 'README.md', "a table row for #{name}") do |m|
        line = m[0].gsub("`#{from_ref}`") { "`#{to_ref}`" }
        sub_once(line, /\|[ \t]*#{Regexp.escape(release[:old])}[ \t]*\|[ \t]*\z/, 'README.md',
                 "version #{release[:old]} in the row of #{name}") { "| #{release[:new]} |" }
      end
      # the example that picks the chart
      example = /^([ \t]*chart=#{Regexp.escape(name)}[ \t]*\n[ \t]*version=)#{Regexp.escape(release[:old])}(?=[ \t]*$)/
      text = text.gsub(example) { "#{Regexp.last_match(1)}#{release[:new]}" }
    end
    write.call('README.md', text)

    # In a chart's README, --version and links to this repository mean its current release.
    raw = home.sub('github.com', 'raw.githubusercontent.com')
    links = %r{(?:#{Regexp.escape(home)}|#{Regexp.escape(raw)})/[^\s()<>"'`\]]*}
    releases.each do |name, release|
      path = "charts/#{name}/README.md"
      next unless files.include?(path)

      old, new = release.values_at(:old, :new)
      text = read.call(path).gsub(/(--version )#{Regexp.escape(old)}(?![\w+-]|\.\w)/) { "#{Regexp.last_match(1)}#{new}" }
      write.call(path, text.gsub(links) { |url| url.gsub("/#{name}-#{old}/") { "/#{name}-#{new}/" } })
    end

    # the parameter table of mcp-server states its default images
    if owners.include?(SERVER) || (library_moves && tests)
      path = "charts/#{SERVER}/README.md"
      rows = 0
      text = read.call(path).lines.map do |line|
        next line unless line.start_with?('|') && line.include?("`#{repository}`") && line.include?("`#{old_tag}`")

        rows += 1
        line.gsub("`#{old_tag}`") { "`#{new_tag}`" }
      end.join
      refuse("#{path}: no parameter table row states #{repository} #{old_tag}") if rows.zero?
      write.call(path, text)
    end

    upstream_link = upstream && "[#{upstream.sub('https://github.com/', '')}](#{upstream})"
    # what the reader of a release note can look up about the new image
    source = if rebuilt
               "`#{new_tag}` is a rebuild of version #{version_of.call(new_tag)}: the version is the same as in " \
                 "`#{old_tag}`."
             elsif upstream_link
               "For what changed upstream, see #{upstream_link}."
             end
    releases.each do |name, release|
      version = release[:new]
      at_tag = "#{home}/blob/#{name}-#{version}"
      moves = "from `#{from_ref}` to `#{new_tag}`"
      server, test, presets, own = release.values_at(:server, :test, :presets, :own)
      changes = []
      if name == LIBRARY
        what = [('server' if owners.include?(SERVER)), ('`helm test`' if tests)].compact.join(' and ')
        lead = "`#{name}` #{version} updates the default #{what} image #{moves}."
        changes << "The default #{what} image is now `#{to_ref}`, pinned by digest."
      else
        subject = if server
                    name == SERVER ? 'its default image' : "the #{upstream_link} server image"
                  elsif test
                    'the image of its `helm test` pod'
                  elsif !presets.empty?
                    "the image of its #{presets.map { |p| "`#{p}`" }.join(' and ')} preset"
                  else
                    'its pin'
                  end
        lead = "`#{name}` #{version} updates #{subject} #{moves}."
        lead += ' Its server image is the same as before.' if test && !server
        # a chart that moves only for the library, whose default server image it replaces with its own
        if !server && !test && presets.empty? && !own && owners.include?(SERVER)
          lead = "`#{name}` #{version} is built on `#{LIBRARY}` #{library[:new]}, which updates the default server " \
                 "image #{moves}. This chart does not use that image."
        end
        if server
          kind = name == SERVER ? 'default' : 'server'
          also = test ? ' The `helm test` pod uses it too.' : ''
          changes << "The #{kind} image is now `#{to_ref}`, pinned by digest.#{also}"
        elsif test
          changes << "The `helm test` pod's image is now `#{to_ref}`, pinned by digest."
        end
        presets.each { |preset| changes << "The `#{preset}` preset now sets `#{to_ref}`, pinned by digest." }
        changes << "The chart is built on `#{LIBRARY}` #{library[:new]}; it was #{library[:old]}." if library
      end
      changes << "The pin is now `#{to_ref}`." if changes.empty?

      body = [lead, '', '## What changed', '', changes.map { |change| "- #{change}" }, '',
              'Nothing else in the chart changed: no value was added, renamed or removed, and no template changed.',
              *source, '',
              "## Upgrading from #{release[:old]}", '']
      if name == LIBRARY
        body += ["`#{LIBRARY}` is a library: you cannot install it. A chart built on it takes this change in a " \
                 'release of its own.', '',
                 'To verify the chart signature, follow the', "[verification guide](#{at_tag}/README.md#verify-a-chart-release)."]
      else
        command = "helm upgrade my-release #{HELM_REPOSITORY}/#{name} --version #{version}"
        body += ['Replace `my-release` with the name of your installed release.', '',
                 '```bash', 'helm repo update', "#{command} --reset-then-reuse-values", '```', '',
                 'The command needs Helm 3.14 or newer.']
        keys = []
        keys += %w[image.tag image.digest] if server
        keys += %w[helmTest.image.tag helmTest.image.digest] if test
        unless keys.empty?
          either = ->(names) { [names[0..-2].join(', '), names.last].reject(&:empty?).join(' or ') }
          listed = either.call(keys.map { |key| "`#{key}`" })
          repositories = either.call(keys.map { |key| "`#{key.sub(/[^.]+\z/, 'repository')}`" }.uniq)
          body += ["If you set #{listed} yourself, that command applies your value again, so you do not get the new image.",
                   "Where your #{repositories} names another image than the chart's default, keep the tag and digest " \
                   'beside it: they belong to that image.',
                   'Remove any other of these keys from your values file, and use `--reset-values -f my-values.yaml` in ' \
                   'place of `--reset-then-reuse-values`.',
                   '`--reset-values` drops every setting you do not pass again, so the file must hold all the others you ' \
                   'want to keep;', '`helm get values my-release -o yaml` shows the ones your release has now.']
        end
        presets.each do |preset|
          url = "#{home.sub('github.com', 'raw.githubusercontent.com')}/#{name}-#{version}" \
                "/charts/#{name}/presets/#{preset}.yaml"
          body += ['', "If you installed with the `#{preset}` preset, that command keeps the old image, because your " \
                       'release holds the values of the preset you installed.',
                   'Pass the preset of this version instead, followed by your own `-f` files and `--set` flags:', '',
                   '```bash', 'helm repo update', "#{command} \\", "  -f #{url}", '```']
        end
        body += ['', 'To verify the chart signature, follow the',
                 "[verification guide](#{at_tag}/README.md#verify-a-chart-release)",
                 'and add `--verify --keyring ./helm-public.gpg` to the command.']
      end
      body += ['', "[Chart README](#{at_tag}/charts/#{name}/README.md)"]
      write.call(release[:notes], "#{body.flatten.join("\n")}\n")
    end

    shared.call('--check')
    script('check-release-notes.sh', in_work.call('charts'), in_work.call(NOTES))

    result = changed.call + releases.values.map { |release| release[:notes] }

    # The reader's list: where an old version number is still written, as it will be after the move, and
    # the comment lines noted above, which are found by their text: the changelog shifts a Chart.yaml.
    # The image's is looked for everywhere; a chart's own in its README and the root one, outside upgrade
    # notes and other charts' rows and examples. scripts/ holds test inputs, not claims. A rebuild keeps
    # the version, so only the old tag is old then.
    number = (rebuilt ? old_tag : version_of.call(old_tag)).sub(/\Av/, '')
    list = []
    git(root, 'ls-files', '-z').split("\0").sort.each do |path|
      next if path.start_with?("#{NOTES}/", 'scripts/') || File.basename(path) == 'Chart.lock'

      full = File.join(result.include?(path) ? work : root, path)
      next if File.symlink?(full) || !File.file?(full)

      text = File.binread(full).force_encoding('UTF-8')
      next unless text.valid_encoding? && !text.include?("\0")

      text = text.gsub(CHANGES) { |block| "\n" * block.count("\n") } if File.basename(path) == 'Chart.yaml'
      lines = text.lines
      own = releases.select { |name, _| path == 'README.md' || path == "charts/#{name}/README.md" }
      notes = own.empty? ? [] : upgrade_notes(lines)
      lines.each.with_index(1) do |line, at|
        chart = own.any? do |name, release|
          row = line[/\A\| \[`([^`]+)`\]/, 1]
          picked = at > 1 && line =~ /\A[ \t]*version=/ && lines[at - 2][/\A[ \t]*chart=(\S+)/, 1]
          line =~ mention(release[:old]) && !notes.include?(at) && [nil, false, name].include?(row) &&
            [nil, false, name].include?(picked)
        end
        list << "#{path}:#{at}: #{line.strip}" if chart || line =~ mention(number) || noted.include?([path, line])
      end
    end

    # Move the result in; on any failure, an interrupt included, put back what was written.
    written = []
    begin
      result.each do |path|
        target = File.join(root, path)
        written << [target, File.file?(target) ? File.binread(target) : nil]
        File.binwrite(target, File.binread(in_work.call(path)))
      end
    rescue Exception => e # rubocop:disable Lint/RescueException
      written.reverse_each do |target, before|
        if before.nil?
          FileUtils.rm_f(target)
        elsif File.binread(target) != before
          File.binwrite(target, before)
        end
      rescue SystemCallError => failed
        warn clean("update-chart-image: could not restore #{target}, restore it with git: #{failed.message}")
      end
      refuse("could not write the result: #{e.message}")
    end

    puts list
    moves = releases.map { |name, release| "#{name} #{release[:old]} -> #{release[:new]}" }
    warn "update-chart-image: #{repository} #{old_tag} -> #{new_tag}; #{moves.join(', ')}"
  end
rescue StandardError => e
  refuse("#{e.class}: #{e.message}")
end
RUBY
