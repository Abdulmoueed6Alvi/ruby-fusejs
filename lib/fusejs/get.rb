# frozen_string_literal: true

module FuseJS
  # @api private
  # Fuse.js's default get_fn: follow a key path through hashes, arrays and
  # objects. Values inside arrays come back as { v: text, i: position }.
  module Get
    module_function

    def call(obj, path)
      list = []
      arr = false
      path = path.to_s.split(".", -1) unless path.is_a?(Array)
      deep_get = lambda do |current, index, array_index|
        return if current.nil?

        segment = path[index]
        if segment.nil? || segment == ""
          list << (array_index.nil? ? current : { v: current, i: array_index })
        else
          value = read(current, segment)
          return if value.nil?

          if index == path.length - 1 && scalar?(value)
            text = Util.to_js_string(value)
            list << (array_index.nil? ? text : { v: text, i: array_index })
          elsif value.is_a?(Array)
            arr = true
            value.each_with_index { |item, i| deep_get.call(item, index + 1, i) }
          elsif !path.empty?
            deep_get.call(value, index + 1, array_index)
          end
        end
      end
      deep_get.call(obj, 0, nil)
      arr ? list : list[0]
    end

    def scalar?(value)
      value.is_a?(String) || value.is_a?(Numeric) || value == true || value == false || value.is_a?(Symbol)
    end

    def read(obj, segment)
      case obj
      when Hash
        return obj[segment] if obj.key?(segment)

        sym = segment.to_sym
        obj.key?(sym) ? obj[sym] : nil
      when Array
        segment.match?(/\A\d+\z/) ? obj[segment.to_i] : nil
      when String, Numeric, true, false, nil then nil
      else
        obj.respond_to?(segment) && obj.method(segment).arity.zero? ? obj.public_send(segment) : nil
      end
    end
  end
end
