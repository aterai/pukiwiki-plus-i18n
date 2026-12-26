#!/usr/bin/env ruby
# frozen_string_literal: true

require 'fileutils'

# PukiWiki の符号化されたページファイルを、ページ名のディレクトリ配下へ
# index.wiki としてコピーする。
#
#   wiki/5377696E672F5472617665727365416C6C4E6F646573.txt
#     -> <コピー先>/TraverseAllNodes/index.wiki
#
# 使い方:
#   ruby wiki_copy.rb <元ディレクトリ> <コピー先ディレクトリ> [-n|--dry-run] [--mkdir]
#
#   例: ruby wiki_copy.rb wiki C:/Users/aterai/jst/examples

PAGE_PREFIX = 'Swing/'
TARGET_NAME = 'index.wiki'
ENCODED_STEM_RE = /\A(?:[0-9A-F]{2})+\z/.freeze

# ディレクトリ名として使えない文字の置換。':' は page.rb の変換規則に合わせる。
NAME_ESCAPES = { ':' => '_', '/' => '_', '\\' => '_' }.freeze

# 符号化されたファイル名を復号する。符号化されていなければ nil を返す。
def decode_basename(basename)
  stem = File.basename(basename, File.extname(basename))
  return nil unless ENCODED_STEM_RE.match?(stem)

  page = stem.scan(/../).map(&:hex).pack('C*').force_encoding(Encoding::UTF_8)
  page.valid_encoding? ? page : nil
end

# 復号したページ名から、先頭の "Swing/" を除いたディレクトリ名を作る。
def to_dirname(page)
  page.delete_prefix(PAGE_PREFIX).gsub(%r{[:/\\]}) { |char| NAME_ESCAPES[char] }
end

def main
  args = ARGV.dup
  dry_run = !args.reject! { |arg| ['-n', '--dry-run'].include?(arg) }.nil?
  mkdir = !args.reject! { |arg| arg == '--mkdir' }.nil?
  srcpath, tgtpath = args
  srcmask = '5377696E672F*.txt'

  if srcpath.nil? || tgtpath.nil?
    warn 'usage: ruby wiki_copy.rb <srcdir> <tgtdir> [-n|--dry-run] [--mkdir]'
    exit 1
  end

  [srcpath, tgtpath].each do |dir|
    next if File.directory?(dir)

    warn "#{dir}: No such directory"
    exit 1
  end

  copied = 0
  Dir.glob("#{srcpath}/#{srcmask}").sort.each do |path|
    page = decode_basename(File.basename(path))
    next if page.nil? # 符号化されていないファイルは対象外

    dirname = to_dirname(page)
    dirpath = File.join(tgtpath, dirname)
    unless File.directory?(dirpath)
      # 対応する example ディレクトリが無い場合はページ名の食い違いを疑う。
      unless mkdir
        warn "skip: #{dirname} (no such directory; use --mkdir to create)"
        next
      end
      FileUtils.mkdir_p(dirpath) unless dry_run
    end

    target = File.join(dirpath, TARGET_NAME)
    puts "#{path} -> #{target}"
    FileUtils.cp(path, target) unless dry_run # 既存の index.wiki は上書き
    copied += 1
  end

  puts dry_run ? "#{copied} files would be copied (dry run)" : "#{copied} files copied"
end

main
