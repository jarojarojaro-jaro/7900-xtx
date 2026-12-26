# ruby -Ibuild/core system_checkpoint_test.rb   The checkpoint after the system message, with a target and a drafter that only record.
require 'minitest/autorun'
require 'citri/prompt_cache'
class SystemEndTest < Minitest::Test
  class Target
    attr_reader :tokens
    def initialize = @tokens = []
    def position = @tokens.size
    def state_bytes = 16
    def kv_bytes(n) = 8*n
    def snapshot = [[], position]
    def rewind(n, state)
      raise 'wrong checkpoint' unless (state ? state.last : 0) == n
      @tokens.slice!(n..)
    end
    def transfer_kv(*) = nil
  end
  class Cache < Citri::PromptCache
    attr_reader :stops, :checkpoints
    def bind(*) = @target ||= Target.new
    def prefill_segment(ids, pos, stop, _) = (@stops ||= []) << (@target.tokens.concat(ids[pos...stop]); stop)
    def decode(ids, *) = @target.tokens << ids.last
  end
  def run_chat(cache, ids, system) = (cache.stops&.clear; cache.generate(ids, 1, sampling: nil, seed: 1, reuse: true, system_end: system) { }; [cache.cached_tokens, cache.stops.dup])
  def chat(system, *rest) = (1..system).to_a + rest.flat_map { |first, n| (first...first+n).to_a }

  def test_a_new_chat_goes_on_from_the_system_message
    c = Cache.new(100_000, ram_mib: 1)
    assert_equal [0, [5800, 5899]], run_chat(c, chat(5800, [10**6, 100]), 5800)
    assert_equal [5800, [5839]], run_chat(c, chat(5800, [2*10**6, 40]), 5800)
  end
  def test_it_outlives_a_long_chat
    c = Cache.new(200_000, ram_mib: 1)
    run_chat(c, chat(5800, [10**6, 90_000]), 5800)
    assert_includes c.checkpoints.keys, 5800
    assert_equal 5800, run_chat(c, chat(5800, [2*10**6, 40]), 5800).first
  end
  def test_a_short_system_message_or_none_changes_nothing
    [20, 1023, nil].each { |n| assert_equal [0, [8192, 8999]], run_chat(Cache.new(100_000, ram_mib: 1), (1..9000).to_a, n) }
  end
  def test_the_edges
    assert_equal [0, [1024, 1999]], run_chat(Cache.new(100_000, ram_mib: 1), (1..2000).to_a, 1024)
    assert_equal [0, [1999]], run_chat(Cache.new(100_000, ram_mib: 1), (1..2000).to_a, 1999 + 1)
    assert_equal [0, [8192, 8999]], run_chat(Cache.new(100_000, ram_mib: 1), (1..9000).to_a, 8192)
  end
end
