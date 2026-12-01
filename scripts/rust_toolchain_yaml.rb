# Read YAML syntax nodes rather than loading arbitrary Ruby objects. Psych decodes
# literal/folded scalars; the scanner still needs their original source lines.
require 'json'
require 'psych'

def pairs(node)
  return [] unless node.is_a?(Psych::Nodes::Mapping)
  node.children.each_slice(2).select { |key, _| key.is_a?(Psych::Nodes::Scalar) }
end

def lookup(node, name)
  pair = pairs(node).find { |key, _| key.value == name }
  pair && pair.last
end

def scalar(node)
  node.value if node.is_a?(Psych::Nodes::Scalar)
end

def script_lines(node, source)
  start = node.start_line + 1
  block = [Psych::Nodes::Scalar::LITERAL, Psych::Nodes::Scalar::FOLDED].include?(node.style)
  return node.value.lines.map { |line| [start, line.chomp] } unless block

  # Folding, indentation and chomping only affect whitespace in block scalars.
  # Map each decoded line to its first non-whitespace character in the source.
  positions = source[start...node.end_line].each_with_index.flat_map do |line, offset|
    [start + offset + 1] * line.count("^ \t\r\n")
  end
  cursor = 0
  node.value.lines.map do |line|
    number = positions[cursor] || start + 1
    cursor += line.count("^ \t\r\n")
    [number, line.chomp]
  end
end

def scan(node, source, output, inherited_shell = nil)
  if node.is_a?(Psych::Nodes::Mapping)
    runner = scalar(lookup(node, 'runs-on'))
    defaults = lookup(lookup(node, 'defaults'), 'run')
    default_shell = scalar(lookup(defaults, 'shell')) || inherited_shell
    default_shell ||= 'pwsh' if runner&.start_with?('windows-')
    shell = scalar(lookup(node, 'shell')) || default_shell
    pairs(node).each do |key, value|
      if value.is_a?(Psych::Nodes::Scalar)
        if %w[run script].include?(key.value)
          output << {shell: (shell || 'bash'), lines: script_lines(value, source)}
        else
          output << {key: key.value, value: value.value, number: key.start_line + 1}
        end
      else
        scan(value, source, output, default_shell)
      end
    end
  else
    (node.children || []).each { |child| scan(child, source, output, inherited_shell) }
  end
end

begin
  result = ARGV.to_h do |path|
    text = File.read(path, encoding: 'UTF-8')
    output = []
    scan(Psych.parse_stream(text, filename: path), text.lines, output)
    [path, output]
  end
  puts JSON.generate(result)
rescue Psych::SyntaxError => error
  warn error.message
  exit 1
end
