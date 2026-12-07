# frozen_string_literal: true

require "open3"

module RubyLLM
  module MistralVibe
    # Executes CLI subprocesses using non-blocking IO.select with wall-clock timeouts.
    module ProcessIo
      READ_CHUNK_SIZE = 65_536

      module_function

      def capture command, working_directory:, process_opts:
        with_process command, working_directory, process_opts[:env] do |stdout, stderr, wait_thread|
          deadline = monotonic_now + process_opts[:timeout]
          buffers = drain_ios([stdout, stderr], deadline, wait_thread) { |_io, _chunk| nil }
          wait_for_exit wait_thread, deadline, process_opts[:timeout]
          [buffers[stdout], buffers[stderr], wait_thread.value]
        end
      end

      def stream_lines command, working_directory:, process_opts:, &on_line
        with_process command, working_directory, process_opts[:env] do |stdout, stderr, wait_thread|
          deadline = monotonic_now + process_opts[:timeout]
          stderr_text = stream_until_eof [stdout, stderr], deadline, wait_thread, &on_line
          wait_for_exit wait_thread, deadline, process_opts[:timeout]
          [stderr_text, wait_thread.value]
        end
      end

      def stream_until_eof ios, deadline, wait_thread, &on_line
        stdout, stderr = ios
        line_buffer = +""
        buffers = drain_ios ios, deadline, wait_thread do |io, chunk|
          emit_lines line_buffer, chunk, &on_line if io.equal? stdout
        end
        yield line_buffer unless line_buffer.empty?
        buffers[stderr]
      end

      def with_process command, working_directory, env
        stdin, stdout, stderr, wait_thread = Open3.popen3(
          env, *command, chdir: working_directory, pgroup: true
        )
        stdin.close unless stdin.closed?
        yield stdout, stderr, wait_thread
      ensure
        close_ios [stdin, stdout, stderr]
      end

      def drain_ios ios, deadline, wait_thread, &on_chunk
        open_ios = ios.dup
        buffers = ios.to_h { |io| [io, +""] }
        until open_ios.empty?
          read_ready_ios(open_ios, deadline, wait_thread).each do |io|
            process_io_read io, open_ios, buffers, &on_chunk
          end
        end
        buffers
      end

      def read_ready_ios open_ios, deadline, wait_thread
        remaining = deadline - monotonic_now
        timeout_process! wait_thread if remaining <= 0

        ready = IO.select open_ios, nil, nil, remaining
        timeout_process! wait_thread if ready.nil?
        ready[0]
      end

      def process_io_read io, open_ios, buffers
        chunk = io.read_nonblock READ_CHUNK_SIZE, exception: false
        return if chunk == :wait_readable
        return open_ios.delete io if chunk.nil?

        buffers[io] << chunk
        yield io, chunk
      end

      def emit_lines line_buffer, chunk
        line_buffer << chunk
        while (newline_idx = line_buffer.index "\n")
          yield line_buffer.slice!(0..newline_idx)
        end
      end

      def wait_for_exit wait_thread, deadline, timeout
        remaining = [deadline - monotonic_now, 0.1].max
        return if wait_thread.join remaining

        terminate_process_group wait_thread
        message = "Mistral Vibe CLI timed out after #{timeout} seconds"
        fail RubyLLM::Providers::MistralVibe::TimeoutError, message
      end

      def timeout_process! wait_thread
        terminate_process_group wait_thread
        fail RubyLLM::Providers::MistralVibe::TimeoutError, "Mistral Vibe CLI timed out"
      end

      def terminate_process_group wait_thread
        Process.kill "TERM", -wait_thread.pid
        wait_thread.join 2
        Process.kill "KILL", -wait_thread.pid
        wait_thread.join
      rescue Errno::ESRCH, Errno::ECHILD
        nil
      end

      def close_ios ios
        ios.compact.each do |io|
          io.close unless io.closed?
        rescue IOError
          nil
        end
      end

      def monotonic_now
        Process.clock_gettime Process::CLOCK_MONOTONIC
      end
    end
  end
end
