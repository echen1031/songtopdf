# frozen_string_literal: true

require "erb"

module Songbase
  # Songbase-style lyrics: chords in brackets above text; stanza digits merge onto the next line
  # with stanza-inline; indented lines (2+ spaces) as chorus. Wraps stanzas/choruses for PDF column breaks.
  class LyricsChordHtml
    Segment = Struct.new(:chord, :text, keyword_init: true)

    class << self
      def build(lyrics)
        new(lyrics.to_s).build
      end

      # Returns [head_html, tail_html].
      # head_html = everything up to and including the first stanza-block or
      # chorus-block (used to wrap the song title and first stanza together in
      # one break-inside:avoid container so they never get separated).
      # tail_html = everything after that first block.
      # If no block is found all lyrics land in head_html so they stay with the title.
      def build_split(lyrics)
        html = build(lyrics).to_s
        m = html.match(/<div class="(?:stanza|chorus)-block">/)
        return [html.html_safe, "".html_safe] unless m

        pos = m.end(0)
        depth = 1
        while depth > 0
          next_open  = html.index("<div", pos)
          next_close = html.index("</div>", pos)
          break unless next_close

          if next_open && next_open < next_close
            depth += 1
            pos = next_open + 4
          else
            depth -= 1
            pos = next_close + 6
          end
        end

        [html[0...pos].html_safe, html[pos..].html_safe]
      end
    end

    def initialize(lyrics)
      @lyrics = lyrics
    end

    def build
      lines = @lyrics.each_line.map(&:chomp)
      out = +""
      i = 0
      stanza_open = false
      chorus_open = false

      while i < lines.length
        line = lines[i]

        if line.strip.empty?
          out << render_spacer
          i += 1
          next
        end

        if stanza_only?(line)
          out << close_chorus(chorus_open)
          chorus_open = false
          out << close_stanza(stanza_open)
          stanza_open = false

          num = line.strip
          j = i + 1
          while j < lines.length && lines[j].strip.empty?
            out << render_spacer
            j += 1
          end

          if j >= lines.length
            out << render_stanza_orphan(num)
            i = j
            next
          end

          if stanza_only?(lines[j])
            out << render_stanza_orphan(num)
            i += 1
            next
          end

          out << %(<div class="stanza-block">\n)
          stanza_open = true
          out << render_line(lines[j], stanza_prefix: num)
          i = j + 1
          next
        end

        if stanza_open
          if chorus_line?(line)
            unless chorus_open
              out << %(<div class="chorus-block">\n)
              chorus_open = true
            end
            out << render_line(line)
          else
            out << close_chorus(chorus_open)
            chorus_open = false
            out << render_line(line)
          end
          i += 1
        else
          out << render_line(line)
          i += 1
        end
      end

      out << close_chorus(chorus_open)
      out << close_stanza(stanza_open)
      out.html_safe
    end

    private

    def close_chorus(open)
      open ? %(</div>\n) : +""
    end

    def close_stanza(open)
      open ? %(</div>\n) : +""
    end

    def stanza_only?(line)
      line.match?(/\A\s*\d+\s*\z/)
    end

    def chorus_line?(line)
      line.match?(/\A {2,}\S/)
    end

    def render_spacer
      %(<div class="lyric-spacer"></div>\n)
    end

    def stanza_prefix_span(num)
      %(<span class="stanza-inline">#{h(num)}.</span> )
    end

    def render_stanza_orphan(num)
      %(<div class="stanza-block"><div class="lyric-line lyric-plain">#{stanza_prefix_span(num)}</div></div>\n)
    end

    def render_line(line, stanza_prefix: nil)
      prefix = stanza_prefix ? stanza_prefix_span(stanza_prefix) : ""

      if line.match?(/\A\s*#/)
        return %(<div class="lyric-meta">#{prefix}#{h(line)}</div>\n)
      end

      if line.include?("[")
        inner = render_wrap_groups(parse_segments(line))
        return %(<div class="lyric-line chord-line">#{prefix}#{inner}</div>\n)
      end

      %(<div class="lyric-line lyric-plain">#{prefix}#{h(line)}</div>\n)
    end

    def parse_segments(line)
      segs = []
      i = 0
      n = line.length
      while i < n
        if line[i] == "["
          j = line.index("]", i + 1)
          break unless j

          chord = line[(i + 1)...j]
          i = j + 1
          k = i
          k += 1 while k < n && line[k] != "["
          text = line[i...k]
          segs << Segment.new(chord: chord, text: text)
          i = k
        else
          k = i
          k += 1 while k < n && line[k] != "["
          text = line[i...k]
          segs << Segment.new(chord: nil, text: text) unless text.empty?
          i = k
        end
      end
      segs
    end

    # Split a chord segment on word boundaries so long lines wrap between words,
    # but keep the chord on the first word of the segment (including a leading space).
    def wrap_parts(text)
      raw = text.to_s
      return [""] if raw.empty?

      raw.scan(/\s*[^\s]+(?:\s+)?|\s+/)
    end

    def wrap_atoms(segs)
      atoms = []
      segs.each do |seg|
        parts = wrap_parts(seg.text)
        parts.each_with_index do |part, idx|
          chord = idx.zero? ? seg.chord : nil
          atoms << Segment.new(chord: chord, text: part)
        end
      end
      atoms
    end

    def mid_word?(atom, nxt)
      nxt &&
        atom.text.to_s != "" &&
        !atom.text.match?(/[ \t]\z/) &&
        !nxt.text.to_s.match?(/\A[ \t]/)
    end

    def wrap_groups(atoms)
      groups = []
      buf = []
      atoms.each_with_index do |atom, idx|
        buf << atom
        unless mid_word?(atom, atoms[idx + 1])
          groups << buf
          buf = []
        end
      end
      groups << buf if buf.any?
      groups
    end

    def render_wrap_groups(segs)
      wrap_groups(wrap_atoms(segs)).map do |group|
        inner = group.each_with_index.map do |atom, idx|
          render_segment(atom, tight: mid_word?(atom, group[idx + 1]))
        end.join
        if group.size > 1
          %(<span class="cw-word">#{inner}</span>)
        else
          inner
        end
      end.join
    end

    def render_segment(seg, tight: false)
      chord_inner = if seg.chord.nil? || seg.chord.empty?
        "&nbsp;"
      else
        h(seg.chord)
      end
      # Keep lyric row height when a chord has no following text on the same line (e.g. "[G]be[C]\n")
      text_inner = lyric_text_html(seg.text, reserve_height: !(seg.chord.nil? || seg.chord.empty?))
      css = tight ? "cw cw-tight" : "cw"
      %(<span class="#{css}"><span class="ch">#{chord_inner}</span><span class="txt">#{text_inner}</span></span>)
    end

    def h(str)
      ERB::Util.html_escape(str)
    end

    # Flex items collapse ordinary leading spaces, which would eat the gap after
    # a chord like "[Em] Lord". Keep that whitespace as &nbsp;.
    # Do not use String#present? — a space-only string is meaningful here.
    def lyric_text_html(text, reserve_height:)
      raw = text.to_s
      if raw.empty?
        return reserve_height ? "&nbsp;" : ""
      end
      if raw.match?(/\A[ \t]+\z/)
        return "&nbsp;" * raw.length
      end

      leading = raw[/\A[ \t]+/].to_s
      rest = raw[leading.length..]
      ("&nbsp;" * leading.length) + h(rest)
    end
  end
end
