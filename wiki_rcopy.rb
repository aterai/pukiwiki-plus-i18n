#!/usr/bin/env ruby
# frozen_string_literal: true

require 'fileutils'

# wiki_copy.rb の逆変換。example ディレクトリ配下の index.wiki を、
# PukiWiki の符号化されたページファイル名でコピーする。
#
#   <元ディレクトリ>/AboveCellTreeToolTips/index.wiki
#     -> <コピー先>/5377696E672F41626F766543656C6C54726565546F6F6C54697073.txt
#
# コピー先に同名ファイルがあれば、その更新日時を保持したまま上書きする。
#
# 使い方:
#   ruby wiki_rcopy.rb <元ディレクトリ> <コピー先ディレクトリ> [-n|--dry-run]
#
#   例: ruby wiki_rcopy.rb C:/Users/aterai/jst/examples C:/tmp/wiki

PAGE_PREFIX = 'Swing/'
SOURCE_NAME = 'index.wiki'
TARGET_EXT = '.txt'

# ページ名を PukiWiki のファイル名(UTF-8 バイト列の大文字16進表記)に符号化する。
def encode_pagename(page)
  page.encode(Encoding::UTF_8).unpack1('H*').upcase + TARGET_EXT
end

# コピー先が既にあれば、その更新日時(と最終アクセス日時)を保持したまま上書きする。
# index.wiki の日時は git の checkout で更新されているため使わない。
# コピー先が無ければ、コピー元の日時を引き継ぐ。
def copy_keeping_timestamp(src, dst)
  unless File.exist?(dst)
    FileUtils.cp(src, dst, preserve: true)
    return
  end

  atime = File.atime(dst)
  mtime = File.mtime(dst)
  FileUtils.cp(src, dst)
  File.utime(atime, mtime, dst)
end

def main
  args = ARGV.dup
  dry_run = !args.reject! { |arg| ['-n', '--dry-run'].include?(arg) }.nil?
  srcpath, tgtpath = args

  if srcpath.nil? || tgtpath.nil?
    warn 'usage: ruby wiki_rcopy.rb <srcdir> <tgtdir> [-n|--dry-run]'
    exit 1
  end

  [srcpath, tgtpath].each do |dir|
    next if File.directory?(dir)

    warn "#{dir}: No such directory"
    exit 1
  end

  copied = 0
  Dir.glob("#{srcpath}/*/#{SOURCE_NAME}").sort.each do |path|
    dirname = File.basename(File.dirname(path))
    target = File.join(tgtpath, encode_pagename(PAGE_PREFIX + dirname))
    puts "#{path} -> #{target}"
    copy_keeping_timestamp(path, target) unless dry_run
    copied += 1
  end

  puts dry_run ? "#{copied} files would be copied (dry run)" : "#{copied} files copied"
end

main
