# ruby -Ibuild/engine/lib -Ibuild/core context_copy_test.rb
require 'minitest/autorun'
require 'citri/engine/qwen4/rx7900xtx/dflash2'

class ContextCopyTest < Minitest::Test
  D = Citri::Engine::Qwen4::RX7900XTX::DFlash2
  C = D::ContextCopy

  # Longest backward match over all earlier positions, the slow way.
  def brute(ids, need)
    n = ids.size
    (need...n).select { |p| ids[p-need,need] == ids[n-need,need] }
  end

  def test_proposals_come_after_a_true_match
    r = Random.new(1); found = missed = 0
    400.times do
      base = Array.new(r.rand(30..200)) { r.rand(5) < 4 ? r.rand(50) : 7 }
      at = r.rand(0..base.size-20); len = r.rand(12..[60,base.size-at].min)
      ids = base + Array.new(r.rand(0..9)) { r.rand(50) } + base[at,len]
      cut = r.rand(1..ids.size)
      c = C.new(ids.first(cut)); ids.drop(cut).each { |t| c << t }
      sources = brute(ids,16).map { |p| ids[p,7] }.select { |x| x.size >= 4 }
      got = c.propose(7)
      if got
        found += 1
        assert_includes sources, got
      else
        missed += 1 if brute(ids,16).any? { |p| ids.size-p >= 4 }
      end
    end
    assert_operator found, :>, 200
    assert_equal 0, missed
  end

  def test_period_shorter_than_the_index_step
    c = C.new([1,2,3]*20)
    got = c.propose(7)
    assert_equal ([1,2,3]*4).first(got.size), got if got
    d = C.new([5]*40); assert(d.propose(7).nil? || d.propose(7).uniq == [5])
  end

  def test_empty_and_short
    [[],[1],[1]*7].each { |ids| assert_nil C.new(ids).propose(7) }
  end

  def test_miss_asks_for_a_longer_match
    a = (1..13).to_a; c = C.new(a.dup + (50..80).to_a + [91,92,93] + a.first(13) )
    # 13 matching tokens, continuation 50..56
    first = c.propose(7)
    assert_equal (50..56).to_a, first if first
    c.observe(0); assert_nil c.propose(7)
  end

  # At a temperature a copied token is kept with the target's own probability.
  def test_sampled_copies_follow_the_target
    s = S::Sampling.new(reasoning: 'off', temperature: 0.7, top_p: 0.95, presence_penalty: 0)
    row = [1,2.0,2,1.5,3,1.0].pack('L<eL<eL<e'); p = s.target(row); r = Random.new(5); seen = Hash.new(0); n = 60_000
    n.times { good,id, = D.accept([[2,{2=>1.0}]],[row,row],s,r); seen[good == 1 ? 2 : id] += 1 }
    p.each { |id,q| assert_in_delta q, seen[id].to_f/n, 0.01 }
  end

  # Greedy output must be the target's own continuation, with and without copies.
  class Target
    attr_reader :position, :rounds
    def initialize(n, &nxt) = (@position, @next, @rounds, @seq = n, nxt, 0, nil)
    def row(id) = [@next.(id), 9.0, (id+1)%97, 1.0].pack('L<eL<e')
    def verify(ids, minimum_keep:) = (@rounds += 1; ids.map { |i| row(i) })
    def commit(n, defer:) = @position += n
    def step(id) = (@position += 1; row(id))
  end

  class Drafter
    attr_reader :drafts, :pending
    def initialize = (@drafts, @pending = 0, true)
    def inject(_p, _n, defer: false) = (raise 'unconsumed' if @pending; @pending = defer)
    def flush_injection = @pending = false
    def lattice(_pos, _anchor)
      @drafts += 1; @pending = false
      ((0...16).map(&:to_f).pack('e16') + ([3.0]+[0.0]*15).pack('e16')*16)*7
    end
  end

  def decode(prompt, sampling, copy)
    t = Target.new(prompt.size) { |id| (id*5+3)%97 }; h = Drafter.new; out = []
    D.decode(t,h,VOCAB,(prompt.last*5+3)%97,300,100_000,8,sampling,Random.new(3),Random.new(4),0.35,nil,
             copy: copy) { |id| out << id }
    [out,t,h]
  end

  def test_same_greedy_output_and_fewer_drafts
    prompt = [1]; 150.times { prompt << (prompt.last*5+3)%97 }
    s = SAMPLING
    a,ta,ha = decode(prompt,s,nil); b,tb,hb = decode(prompt,s,C.new(prompt))
    assert_equal a, b
    assert_equal 300, b.size
    assert_operator tb.rounds, :<, ta.rounds/4
    assert_operator hb.drafts, :<, 5
  end
end

S = Citri::Engine::Qwen4::RX7900XTX
VOCAB = nil
S::Vocab.define_singleton_method(:eog?) { |_v,_id| false }
SAMPLING = S::Sampling.new(reasoning: 'off', temperature: 0.0, presence_penalty: 0)

if ARGV.delete('--time')
  ids = Array.new(440_000) { |i| (i*7919 % 65537) }
  t = Process.clock_gettime(Process::CLOCK_MONOTONIC); c = S::DFlash2::ContextCopy.new(ids)
  puts "build 440K %.1f ms" % ((Process.clock_gettime(Process::CLOCK_MONOTONIC)-t)*1e3)
  t = Process.clock_gettime(Process::CLOCK_MONOTONIC); 20000.times { c.propose(7) }
  puts "propose %.2f us" % ((Process.clock_gettime(Process::CLOCK_MONOTONIC)-t)*1e6/20000)
end
