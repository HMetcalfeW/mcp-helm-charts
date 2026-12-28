#!/usr/bin/env bash
# Print "<chart> <name> <image>" for each entry of every chart's artifacthub.io/images
# (CHARTS/*/Chart.yaml), without repeats. A library chart may list none. Fails, printing nothing, on an
# application chart that lists none, on an image not pinned as repository:tag@sha256:<digest> and when
# there is no image at all.
# Usage: scripts/list-chart-images.sh [CHARTS]   (CHARTS defaults to ./charts)
set -euo pipefail

if ! command -v ruby >/dev/null 2>&1; then
  echo "list-chart-images: ruby not found: it ships with macOS; on Debian and Ubuntu run 'apt install ruby'" >&2
  exit 1
fi

exec ruby -Eutf-8:utf-8 -ryaml -rdate - "$@" <<'RUBY'
# encoding: utf-8
# the lines are split on spaces and handed to registry tools
NAME = /\A[A-Za-z0-9][A-Za-z0-9._-]*\z/
IMAGE = %r{\A[A-Za-z0-9][A-Za-z0-9._/-]*(:[0-9]+/[A-Za-z0-9._/-]+)?:\w[\w.-]*@sha256:[0-9a-f]{64}\z}

abort 'usage: list-chart-images.sh [CHARTS]' if ARGV.size > 1
charts = ARGV.first || 'charts'

def parse(path, text)
  YAML.safe_load(text, permitted_classes: [Date, Time], aliases: true)
rescue ArgumentError, Psych::Exception => e
  abort "#{path}: cannot be read as YAML: #{e.message}"
end

def checked(path, what, value, pattern)
  return value if value.is_a?(String) && value =~ pattern

  abort "#{path}: #{what} #{value.inspect} is not allowed"
end

paths = Dir.glob("#{charts}/*/Chart.yaml").sort
abort "#{charts}: no charts (*/Chart.yaml)" if paths.empty?

lines = paths.flat_map do |path|
  chart = parse(path, File.read(path))
  abort "#{path}: not a mapping" unless chart.is_a?(Hash)

  name = checked(path, 'name', chart['name'], NAME)
  annotations = chart['annotations']
  text = annotations['artifacthub.io/images'] if annotations.is_a?(Hash)
  list = text.nil? ? [] : parse(path, text.to_s)
  abort "#{path}: artifacthub.io/images is not a list" unless list.is_a?(Array)
  abort "#{path}: artifacthub.io/images lists no image" if list.empty? && chart['type'] != 'library'

  list.map do |entry|
    abort "#{path}: artifacthub.io/images entry #{entry.inspect} is not a mapping" unless entry.is_a?(Hash)

    image_name = checked(path, 'image name', entry['name'], NAME)
    "#{name} #{image_name} #{checked(path, 'image', entry['image'], IMAGE)}"
  end
end

# a caller that loops over an empty list would pass without checking anything
abort "#{charts}: no chart lists an image" if lines.empty?
puts lines.uniq
RUBY
