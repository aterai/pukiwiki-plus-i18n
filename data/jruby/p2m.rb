# frozen_string_literal: true

require 'uri'
require 'date'

# HTML/URI escaping helpers used while emitting Markdown.
module HTMLUtils
  HTML_ESCAPES = {
    '&' => '&amp;',
    '"' => '&quot;',
    '<' => '&lt;',
    '>' => '&gt;'
  }.freeze

  # Escapes text placed inside a <pre><code> block.
  CODE_ESCAPES = {
    '<' => '&lt;',
    '>' => '&gt;',
    '&' => '&amp;'
  }.freeze

  URI_ESCAPES = {
    '(' => '%28',
    ')' => '%29',
    ' ' => '%20'
  }.freeze

  module_function

  def escape(str)
    str.gsub(/[&"<>]/) { |char| HTML_ESCAPES[char] }
  end

  def code_escape(str)
    str.gsub(/[<>&]/) { |char| CODE_ESCAPES[char] }
  end

  def uri_encode(str)
    str.gsub(/[() ]/) { |char| URI_ESCAPES[char] }
  end

  # Decodes PukiWiki's hex-pair encoded page filenames.
  def urldecode(str)
    str.gsub(/[A-F\d]{2}/) { |hex| [hex.hex].pack('C*') }
  end
end

# Converts a PukiWiki page into a Jekyll post (front matter + Markdown body).
#
# The source pages are bilingual: the Japanese text is the body itself and the
# English translation lives in `#en{{ ... }}` blocks. Jekyll posts are Japanese
# only, so those blocks are dropped here.
class PukiWikiParser
  include HTMLUtils

  DEFAULT_BASE_URI = 'https://ateraimemo.com/'

  # Emitted to terminate a Markdown list that ends with an indented block.
  LIST_BREAK_COMMENT = '<!-- dummy comment line for breaking list -->'

  # Matches the "---\nfrontmatter\n---\nbody" shape of the source .txt files.
  FRONT_MATTER_RE = %r<
    \A---[\r\n](?<frontmatter>.*?)[\r\n]---[\r\n](?<body>.*)
  >mx.freeze

  # A leading "#name" or "#name(param)" block plugin line.
  PLUGIN_LINE_RE = %r<
      \A\#([^\(]+)\(?([^\)]*)\)?
    >x.freeze

  # Inline PukiWiki markup: plugins, links, kbd, code spans and bold text.
  INLINE_RE = %r~
  &(?<plugin>[0-9A-Za-z_]+)(?:\((?<parameter>[^\)]*)\))?(?:{(?<inline>[^}]+)})?; # inline plugin ex. &new(...){...};
    | \[\[(?<bracket>[^>]+)>?(?<uri>[^\]]*)\]\]   # bracket, URI
    | \[(?<uri>https?://\S+)\s+(?<label>[^\]]+)\] # URI, label
    | (?<uri>#{URI.regexp('http')})               # URI autolink
    | KBD\{(?<kbd>[^\}]+)\}                       # <kbd>
    | ``(?!`)(?<code>(?:(?!``).)*)``              # <code>
    | \'\'(?!\')(?<strong>(?:(?!\'\').)*)\'\'     # <strong>
  ~x.freeze

  # A line that starts a plain paragraph (i.e. no other block marker).
  PARAGRAPH_RE = /\A(?![*\s>:\-+#]|----|\z)/.freeze

  def initialize(base_uri: DEFAULT_BASE_URI)
    @heading_base_level = 2
    @base_uri = base_uri
    @timestamp = ''
  end

  # Post filename: "<pubdate>-<page>.md", or "<page>.md" for undated pages.
  def filename(pw_name)
    decoded_name = HTMLUtils.urldecode(pw_name).sub(':', '_').downcase.split('/').last
    name = decoded_name.sub(/\.txt\z/, '.md')
    return name if @timestamp.nil? || @timestamp.empty?

    "#{@timestamp}-#{name}"
  end

  def has_pubdate?
    @timestamp != ''
  end

  def to_md(src, page)
    @page = page.sub(%r{\ASwing/(.+)\.txt\z}) { $1 }
    @timestamp = ''

    data = FRONT_MATTER_RE.match(src.lstrip)
    if data
      head = build_front_matter(data[:frontmatter])
      return '' if head.nil? # noindex pages are skipped entirely

      body = data[:body]
    else
      head = []
      body = src
    end

    head.join("\n") + parse_body(body).join("\n")
  end

  private

  # Front matter lines, or nil to skip the page entirely.
  def build_front_matter(frontmatter)
    head = ['---', 'layout: post']
    frontmatter.rstrip.split(/\r?\n/).map(&:chomp).each do |line|
      case line
      when /\Apubdate: /
        @timestamp = parse_pubdate(line).strftime('%Y-%m-%d')
      when /\Anoindex: /
        @timestamp = ''
        return nil
      end
      head.push(line)
    end
    head.push('comments: true', "---\n")
    head
  end

  def parse_pubdate(line)
    DateTime.parse(line.sub(/\Apubdate: /, ''))
  end

  def parse_body(body)
    buf = []
    lines = body.rstrip.split(/\r?\n/).map(&:chomp)

    while lines.first
      case lines.first
      when ''
        buf.push(lines.shift)
      when /\A----/
        lines.shift
        buf.push('- - - -') # horizontal rule
      when /\A\*/
        buf.push(parse_h(lines.shift))
      when /\A#code.*\{\{/
        buf.concat(parse_pre2(take_multi_block(lines)))
      when /\A#en\{\{/
        lines.shift
        take_multi_block(lines) # drop the English translation block
      when /\A#.+/
        plugin_output = parse_block_plugin(lines.shift)
        buf.push(plugin_output) unless plugin_output.nil?
      when /\A\s/
        buf.concat(parse_pre(take_block(lines, /\A\s/)))
      when %r{\A//}
        take_block(lines, %r{\A//}) # PukiWiki comment lines are dropped
      when /\A>/
        buf.concat(parse_quote(take_block(lines, /\A>/)))
      when /\A-/
        buf.concat(parse_list('ul', take_list_block(lines)))
      when /\A\+/
        buf.concat(parse_list('ol', take_block(lines, /\A\+/)))
      when /\A:/
        buf.concat(parse_dl(take_block(lines, /\A:/)))
      else
        buf.concat(parse_p(take_block(lines, PARAGRAPH_RE)))
      end
    end
    buf
  end

  def take_block(lines, marker)
    buf = []
    until lines.empty?
      break unless marker.match?(lines.first)

      if %r{\A//}.match?(lines.first)
        lines.shift
      else
        buf.push(lines.shift.sub(marker, ''))
      end
    end
    buf
  end

  # Reads the body of a "#plugin{{ ... }}" block, stopping at the closing "}}".
  def take_multi_block(lines)
    buf = []
    until lines.empty?
      line = lines.shift
      break if /\A\}\}\z/.match?(line)
      next if /\A#code.*\z/.match?(line)

      buf.push(line)
    end
    buf
  end

  # Turns "** Heading [#anchor]" into "### Heading".
  def parse_h(line)
    prefix = '#' * (@heading_base_level + (line.slice(/\A\*{1,4}/).length - 1))
    content = line.gsub(/\A\*+(.+)$/) { $1.gsub(/ +\[#\w+\]$/, '') }
    "#{prefix} #{parse_inline(content).strip}"
  end

  # Collects one list and everything indented under it (code blocks included),
  # stopping at the first line that ends the list.
  def take_list_block(lines)
    marker = /\A-/
    buf = []
    in_code_block = false
    in_list_block = false

    until lines.empty?
      case lines.first
      when %r{\A//}
        lines.shift
      when /\A----/
        buf.push(LIST_BREAK_COMMENT) if in_code_block
        break
      when marker
        buf.push(lines.shift)
        in_list_block = true
        in_code_block = false
      when /\A\s/
        buf.push("##{lines.shift}")
        in_code_block = true
        in_list_block = false
      when /\A#en\{\{/
        buf.push(LIST_BREAK_COMMENT) if in_code_block || in_list_block
        break
      when /\A#code.*\{\{/
        block = []
        until lines.empty?
          line = lines.shift
          block.push(line)
          break if /\A\}\}\z/.match?(line)
        end
        buf.concat(block)
        in_code_block = true
        in_list_block = false
      else
        if in_list_block
          buf.push(LIST_BREAK_COMMENT)
          break
        elsif in_code_block
          buf.push(lines.shift)
        else
          break
        end
      end
    end
    buf
  end

  def parse_list(type, lines)
    marker = type == 'ul' ? /\A-+/ : /\A\++/
    parse_list_items(type, lines, marker)
  end

  def parse_list_items(type, lines, marker)
    buf = []
    level = 0
    in_code_block = false

    until lines.empty?
      line = lines.shift.strip
      marker_match = line.slice(marker)
      if marker_match
        level = marker_match.length - 1
        line = line.sub(marker, '').strip
      end
      indent = '    ' * level
      bullet = type == 'ul' ? '-' : '1.'

      if line.empty?
        # blank line inside a list: nothing to emit
      elsif line.start_with?('#code')
        code_indent = '    ' * (level + 1)
        code_lines = take_multi_block(lines).map { |code| code_indent + code_escape(code) }
        first_line = code_lines.shift.strip
        buf.concat([
                     code_indent,
                     %(#{code_indent}<pre class="prettyprint"><code>#{first_line}),
                     code_lines.join("\n"),
                     '</code></pre>'
                   ])
        in_code_block = false
      elsif line.start_with?('#')
        unless in_code_block
          in_code_block = true
          buf.push(indent)
        end
        tab = "\t" * 2
        code_line = code_escape(line.sub(/\A#\s/, ''))
        buf.push("#{indent}#{tab}#{code_line}")
      elsif line.start_with?('<!--')
        buf.concat(['', line])
        break
      else
        in_code_block = false
        buf.push("#{indent}#{bullet} #{parse_inline(line)}")
      end
    end
    buf
  end

  def parse_dl(lines)
    buf = ['<dl>']
    lines.each do |line|
      dt, dd = line.split('|', 2)
      buf.push("<dt>#{parse_inline(dt)}</dt>")
      buf.push("<dd>#{parse_inline(dd)}</dd>") if dd
    end
    buf.push('</dl>')
    buf
  end

  def parse_quote(lines)
    ['<blockquote><p>', lines.join("\n"), '</p></blockquote>']
  end

  def parse_pre(lines)
    lines.map { |line| "\t#{line}" }
  end

  def parse_pre2(lines)
    code_lines = lines.map { |line| code_escape(line) }
    code_lines[0] = %(<pre class="prettyprint"><code>#{code_lines[0]})
    [code_lines.join("\n"), '</code></pre>']
  end

  def parse_p(lines)
    lines.map { |line| parse_inline(line) }
  end

  def parse_inline(str)
    # %% is PukiWiki's <del>/<strike>; normalize it to Markdown's ~~ first so
    # the main pass below only has to deal with one strikethrough syntax.
    str = str.gsub(/%%(?!%)((?:(?!%%).)*)%%/) { "~~#{$1}~~" }

    str.gsub(INLINE_RE) do
      m = $~
      case
      when m[:plugin]  then parse_inline_plugin(m)
      when m[:bracket] then a_href(m[:uri].strip, m[:bracket], 'pagelink')
      when m[:label]   then a_href(m[:uri].strip, m[:label], '')
      when m[:uri]     then a_href(m[:uri].strip, m[:uri], '')
      when m[:kbd]     then "<kbd>#{m[:kbd]}</kbd>"
      when m[:code]    then "<code>#{m[:code]}</code>"
      when m[:strong]  then "**#{m[:strong]}**"
      else raise 'must not happen'
      end
    end
  end

  def parse_inline_plugin(match)
    plugin = match[:plugin].strip
    parameter = match[:parameter]
    inline = match[:inline]

    case plugin
    when 'jnlp' then '{% jnlp %}'
    when 'jar2' then '{% jar %}'
    when 'zip'  then "{% src %}\n- {% svn %}"
    when 'ref'  then parameter
    when 'new'  then inline.strip
    when 'user' then "*#{parameter}*"
    else plugin
    end
  end

  def parse_block_plugin(line)
    plugin, param = PLUGIN_LINE_RE.match(line)&.captures || []

    case plugin
    when 'download' then "{% download #{param} %}"
    when 'ref' then "![screenshot](#{param})"
    when 'comment' then nil
    else ''
    end
  end

  def a_href(uri, label, css_class)
    text = label.strip
    if css_class.casecmp('pagelink').zero?
      target = uri.strip
      "[#{text}](#{@base_uri}#{escape(target.empty? ? text : target)}.html)"
    else
      "[#{text}](#{uri_encode(uri.strip)})"
    end
  end
end

def main
  srcpath = ARGV[0]
  tgtpath = ARGV[1]
  srcmask = ARGV[2] || '*.txt'

  unless File.exist?(srcpath)
    puts srcpath
    puts 'No such directory'
    return
  end

  parser = PukiWikiParser.new
  Dir.glob("#{srcpath}/#{srcmask}").each do |path|
    basename = File.basename(path)
    output = parser.to_md(File.read(path, encoding: 'utf-8'), HTMLUtils.urldecode(basename))
    post_name = parser.filename(basename)
    # Index pages (_Name.txt) and pages without a pubdate are not posts.
    next if post_name.include?('_') || !parser.has_pubdate?

    puts post_name
    File.open([tgtpath, post_name].join('/'), 'wb') { |file| file.puts(output) }
  end
end

main
