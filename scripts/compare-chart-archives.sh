#!/usr/bin/env bash
# Fail unless two chart archives hold the same entries, each a tar header and its data. Whole headers
# are compared, bar mtime and checksum, which only have to be valid, so that no two tar readers can
# see different names, types or link targets. The released archive is untrusted and is not extracted.
# Usage: scripts/compare-chart-archives.sh FRESH RELEASED. Needs ruby.
set -euo pipefail

(($# == 2)) || {
  echo 'usage: compare-chart-archives.sh FRESH RELEASED' >&2
  exit 2
}

ruby -rzlib -rdigest - "$@" <<'RUBY'
# a number in a tar header: octal digits, padded
def octal(field)
  field[/\A([0-7]+)[ \0]*\z/, 1]&.to_i(8)
end

def entries(path)
  tar = File.open(path, 'rb') do |io|
    gzip = Zlib::GzipReader.new(io, external_encoding: Encoding::BINARY)
    data = gzip.read.b
    # helm reads every gzip member, this reader only the first
    raise 'data after the gzip stream' unless gzip.unused.to_s.empty? && io.read.empty?

    data
  end
  list = []
  extended = ''.b
  offset = 0
  loop do
    header = tar.byteslice(offset, 512)
    raise 'truncated tar' unless header && header.bytesize == 512
    break if header.count("\0") == 512

    # helm rejects a bad checksum or mtime, and bsdtar skips the entry. The sum counts its own
    # field as eight spaces.
    sum = header.bytes.sum - header.byteslice(148, 8).bytes.sum + 8 * ' '.ord
    raise 'bad header checksum' unless octal(header.byteslice(148, 8)) == sum
    raise 'unreadable modification time' unless octal(header.byteslice(136, 12))

    size = octal(header.byteslice(124, 12))
    raise 'unreadable entry size' unless size
    data = tar.byteslice(offset + 512, size)
    raise 'truncated tar' unless data && data.bytesize == size

    header[136, 20] = "\0" * 20 # mtime and checksum
    entry = header + Digest::SHA256.digest(data)
    # a PAX header renames the entry after it, so the two are compared as one
    if header[156] == 'x'
      extended << entry
    else
      list << extended + entry
      extended = ''.b
    end
    offset += 512 + (size + 511) / 512 * 512
  end
  rest = tar.byteslice(offset, tar.bytesize - offset)
  raise 'data after the end of the tar' unless rest.count("\0") == rest.bytesize

  (list << extended).sort
end

begin
  fresh, released = ARGV.map { |path| entries(path) }
rescue StandardError => e
  abort "cannot read an archive: #{e.message}"
end
abort 'the archives differ' unless fresh == released
RUBY
