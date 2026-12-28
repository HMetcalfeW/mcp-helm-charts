#!/usr/bin/env bash
# Check the rules every image in ./images must follow, from its files alone: pinned bases, a final
# stage from scratch that runs as 10001:10001, and a tag X.Y.Z-r<N> that names the version of the
# first FROM and matches the one version label. No parser directive, heredoc or ADD, no stage named
# scratch, no $ in a label's key, and a --from or --mount source is an earlier stage or a pinned image.
# With BASE_REF, if a commit of it used an image's tag, the image's folder must be as it was in that
# commit. Prints <name>:<tag> for each image; on failure prints none. What the built image holds is
# checked by test-hardened-image.sh.
# Usage: scripts/check-hardened-images.sh [BASE_REF]   (run from the repository root)
set -euo pipefail

if ! command -v ruby >/dev/null 2>&1; then
  echo "check-hardened-images: ruby not found: it ships with macOS; on Debian and Ubuntu run 'apt install ruby'" >&2
  exit 1
fi

exec ruby -Eutf-8:utf-8 -ropen3 -rtmpdir - "$@" <<'RUBY'
# encoding: utf-8
PINNED = %r{\A(?:[a-z0-9.-]+(?::\d+)?/)?[a-z0-9._/-]+:\w[\w.-]*@sha256:[0-9a-f]{64}\z}
TAG = /\A(\d+\.\d+\.\d+)-r[1-9]\d*\n?\z/
# The names BuildKit reads in the first line, after any #! line. It takes // and JSON for # too.
DIRECTIVE = %r{\A\s*(?:(?:#|//)\s*(?:syntax|escape|check)\s*=|\{)}i
VERSION_LABEL = /(?<!\S)org\.opencontainers\.image\.version(?![^=\s])/

abort 'usage: check-hardened-images.sh [BASE_REF]' if ARGV.size > 1
base = ARGV.first

def git(*args, env: {})
  out, err, status = Open3.capture3(env, 'git', *args)
  [status.success?, out, err]
end

def git!(*args, env: {})
  ok, out, err = git(*args, env: env)
  abort "check-hardened-images: git #{args.first} failed: #{err.strip}" unless ok
  out
end

# Whether the working files of dir, untracked ones included, are those of the commit. They are read
# through an index of their own, so that what is staged does not matter.
def same_folder?(commit, dir)
  Dir.mktmpdir('check-hardened-images') do |tmp|
    env = { 'GIT_INDEX_FILE' => "#{tmp}/index" }
    git!('read-tree', commit, env: env)
    git!('diff', '--name-only', '--no-renames', commit, '--', dir, env: env).empty? &&
      git!('ls-files', '--others', '--exclude-standard', '--', dir, env: env).empty?
  end
end

# Each instruction as [keyword, rest], with continued lines joined as Docker joins them: comments and
# empty lines do not end one, and an escaped backslash does not continue it.
def instructions(text)
  joined = +''
  list = text.each_line.with_object([]) do |line, found|
    line = line.chomp
    next if line.lstrip.start_with?('#') || (!joined.empty? && line.strip.empty?)

    if line.match?(/(?<!\\)\\[ \t]*\z/)
      joined << line.sub(/\\[ \t]*\z/, '')
      next
    end
    keyword, rest = (joined + line).strip.split(/\s+/, 2)
    joined = +''
    found << [keyword.upcase, rest.to_s] if keyword
  end
  keyword, rest = joined.strip.split(/\s+/, 2)
  list << [keyword.upcase, rest.to_s] if keyword
  list
end

# The keys that a LABEL sets: key=value pairs, or in the old form a key and then its value.
def label_keys(rest)
  words = rest.scan(/(?:"(?:\\.|[^"\\])*"|'[^']*'|\\.|[^\s"'\\])+/)
  words = words.take(1) unless words.first.to_s.include?('=')
  words.map { |word| word[/\A(?:"(?:\\.|[^"\\])*"|'[^']*'|\\.|[^="'\\])*/] }
end

# The images that the flags of an instruction read from: --from, and from= in --mount.
def sources(rest)
  flags = rest.split.map { |word| word.delete(%q("'\\)) }.take_while { |word| word.start_with?('--') }
  flags.flat_map do |flag|
    name, value = flag.split('=', 2)
    case name
    when '--from' then [[flag, value.to_s]]
    when '--mount'
      # a variable could name any image
      next [[flag, '$']] if value.to_s.include?('$')

      value.to_s.split(',').map { |field| field.split('=', 2) }
           .select { |key, _| key.to_s.casecmp?('from') }.map { |_, source| [flag, source.to_s] }
    else []
    end
  end
end

def check(dir, fail_with)
  dockerfile = "#{dir}/Dockerfile"
  tag_file = "#{dir}/tag"
  return fail_with.call("#{dockerfile}: missing") unless File.file?(dockerfile)
  return fail_with.call("#{tag_file}: missing") unless File.file?(tag_file)

  match = TAG.match(File.read(tag_file))
  return fail_with.call("#{tag_file}: must be one line, X.Y.Z-r<N> with N from 1") unless match

  tag = match[0].chomp
  version = match[1]
  text = File.read(dockerfile).delete_prefix("\uFEFF")
  first = text.lines.drop_while.with_index { |line, i| i.zero? && line.start_with?('#!') }.first
  if DIRECTIVE.match?(first.to_s)
    fail_with.call("#{dockerfile}: no parser directive: the first line must not set syntax, escape or check")
  end
  stages = []
  froms = []
  final = []
  instructions(text).each do |keyword, rest|
    words = rest.split
    # an ONBUILD instruction runs in a later stage that starts from this one
    inner, inner_rest = keyword == 'ONBUILD' ? rest.split(/\s+/, 2) : [keyword, rest]
    fail_with.call("#{dockerfile}: no ADD: use COPY") if inner.to_s.upcase == 'ADD'
    if rest.include?('<<')
      fail_with.call("#{dockerfile}: #{keyword}: no heredocs: any << in an instruction is refused")
    end
    # a variable could name the version label a second time
    if inner.to_s.upcase == 'LABEL' && label_keys(inner_rest.to_s).any? { |key| key.include?('$') }
      fail_with.call("#{dockerfile}: #{keyword}: no $ in the key of a label")
    end
    if keyword == 'FROM'
      ref, as, name = words.drop_while { |word| word.start_with?('--') }
      earlier = stages.include?(ref.to_s.downcase)
      unless ref == 'scratch' || earlier || PINNED.match?(ref.to_s)
        fail_with.call("#{dockerfile}: FROM #{ref}: must be <repository>:<tag>@sha256:<digest>, " \
                       'an earlier stage or scratch')
      end
      froms << ref.to_s
      stage = as.to_s.casecmp?('AS') ? name.to_s.downcase : nil
      # the final FROM scratch would start from such a stage
      fail_with.call("#{dockerfile}: FROM #{ref}: no stage may be named scratch") if stage == 'scratch'
      stages << stage
      final = []
      next
    end
    # --from and from= can pull an image of their own, so it is pinned like a FROM
    sources(inner_rest.to_s).each do |flag, source|
      next if stages[0...-1].include?(source.downcase) || PINNED.match?(source)
      next if source.match?(/\A\d+\z/) && source.to_i < stages.size - 1

      fail_with.call("#{dockerfile}: #{keyword} #{flag}: must be an earlier stage or a pinned image")
    end
    final << [keyword, rest]
  end
  return fail_with.call("#{dockerfile}: no FROM") if froms.empty?

  unless PINNED.match?(froms.first) && froms.first[/:([^:@\/]+)@/, 1].to_s.match?(/\A#{Regexp.escape(version)}(-|\z)/)
    fail_with.call("#{tag_file}: #{version} is not the version of the first FROM, #{froms.first}")
  end
  fail_with.call("#{dockerfile}: the final stage must be FROM scratch") unless froms.last == 'scratch'
  user = final.reverse.find { |keyword, _| keyword == 'USER' }
  unless user && user[1].strip == '10001:10001'
    fail_with.call("#{dockerfile}: the final stage must set USER 10001:10001")
  end
  fail_with.call("#{dockerfile}: the final stage must not RUN: it has no shell") if final.any? { |k, _| k == 'RUN' }
  final.each do |keyword, rest|
    next unless %w[ENTRYPOINT CMD].include?(keyword) && !rest.lstrip.start_with?('[')

    fail_with.call("#{dockerfile}: #{keyword} must be in exec form, [\"...\"]: the image has no shell")
  end
  labels = final.select { |keyword, _| keyword == 'LABEL' }.map { |_, rest| rest }.join(' ')
  if labels.delete(%q("'\\)).scan(VERSION_LABEL).size > 1
    fail_with.call("#{dockerfile}: the label org.opencontainers.image.version must be set once")
  end
  label = labels[/org\.opencontainers\.image\.version="?([^"\s]*)"?/, 1]
  fail_with.call("#{dockerfile}: the label org.opencontainers.image.version must be #{tag}") unless label == tag
  "#{File.basename(dir)}:#{tag}"
end

dirs = Dir.glob('images/*').select { |path| File.directory?(path) }.sort
abort 'images: no image folders' if dirs.empty?

failures = []
fail_with = lambda do |message|
  failures << message
  nil
end
images = dirs.map { |dir| check(dir, fail_with) }

# A tag is published once, from the folder that first had it. So a tag that any commit of the base
# used, even one since reverted, stays with that folder's contents.
if base
  unless git!('rev-parse', '--is-shallow-repository').strip == 'false'
    abort 'check-hardened-images: a shallow clone hides the tags used before: fetch the whole history'
  end
  ok, tip, = git('rev-parse', '--verify', '--quiet', '--end-of-options', "#{base}^{commit}")
  abort "check-hardened-images: no commit named #{base}" unless ok
  dirs.each do |dir|
    tag_file = "#{dir}/tag"
    next unless File.file?(tag_file) # already failed above

    tag = File.read(tag_file).strip
    git!('rev-list', '--full-history', tip.strip, '--', dir).split.each do |commit|
      entry = git!('ls-tree', commit, '--', tag_file).split
      # no tag file: the commit that removed the image
      next if entry.empty? || git!('cat-file', 'blob', entry[2]).strip != tag
      next if same_folder?(commit, dir)

      failures << "#{dir}: commit #{commit[0, 12]} of #{base} used the tag #{tag} with other contents: raise r<N>"
      break
    end
  end
end

abort failures.join("\n") unless failures.empty?
puts images
RUBY
