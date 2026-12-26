# ruby -Ibuild/engine/lib -Ibuild/core draft_tree_test.rb
require 'minitest/autorun'
require 'citri/engine/museglimmer15/rx7900xtx/muse_speculative'

# The draft tree must pick the likeliest nodes and must not change what the target writes. CPU only.
class DraftTreeTest < Minitest::Test
  Q = Citri::Engine::MuseGlimmer15::RX7900XTX
  D = Q::DFlash2
  VOCAB = 40
  Q::Vocab.define_singleton_method(:eog?) { |_vocab, _id| false }

  # The next token's logits depend on the last three tokens, so a row computed for the wrong path shows.
  def self.logits(history)
    a, b, c = history.last(3)
    noise = Random.new(((a*1009+b)*1009+c)*7+1)
    sure = (a+b+c) % 3 != 0
    Array.new(VOCAB) { (sure ? 11 : 2.5)*noise.rand }
  end

  def self.row(history)
    values = logits(history)
    values.each_index.sort_by { |i| -values[i] }.first(20).flat_map { |i| [i, values[i]] }.pack('L<e'*20)
  end

  # Rows as the GPU returns them: each one's history is its path in the tree.
  class Target
    attr_reader :tokens, :rounds, :branched
    def initialize(prompt) = (@tokens, @rounds, @branched = prompt.dup, 0, 0)
    def position = @tokens.size
    def verify(ids, parents)
      @ids = ids
      paths = []
      ids.each_with_index { |id, i| paths << ((i.zero? ? @tokens : paths[parents ? parents[i] : i-1]) + [id]) }
      paths.map { |path| DraftTreeTest.row(path) }
    end

    def commit(path)
      raise 'not a path' unless path.first.zero? && path.each_cons(2).all? { |a, b| a < b }
      @branched += 1 if path.last >= path.size
      @rounds += 1
      @tokens.concat(@ids.values_at(*path))
    end
  end

  # A noisy copy of the target's own scores along the lattice's transitions: depth i knows the anchor and one predecessor.
  class Drafter
    def initialize(target, noise, sharp = 1) = (@target, @noise, @sharp, @random = target, noise, sharp, Random.new(3))
    def inject_path(position, path)
      raise 'features of the wrong rows' unless position+path.size == @target.position
    end

    # As the engine: seven depths, and the other eight when asked for.
    attr_reader :rests
    def lattice(_pos, anchor)
      @whole = scores(anchor, 15)
      @whole.byteslice(0, 7*1088)
    end

    def rest_lattice
      @rests = @rests.to_i+1
      @whole.byteslice(7*1088, 8*1088)
    end

    def scores(anchor, size)
      history = @target.tokens.last(2) + [anchor]
      previous = [history]
      size.times.map do
        # Sixteen candidates from the best histories' own distributions.
        best = DraftTreeTest.logits(previous.first)
        ids = best.each_index.sort_by { |i| -best[i] - @noise*@random.rand }.first(16)
        rows = Array.new(16) do |k|
          values = DraftTreeTest.logits(previous[k] || previous.first)
          ids.map { |id| @sharp*(values[id] + @noise*(@random.rand-0.5)) }
        end
        previous = ids.map { |id| previous.first.last(2) + [id] }
        ids.map(&:to_f).pack('e*') + rows.map { |r| r.pack('e*') }.join
      end.join
    end
  end

  def sampling(temperature) = Q::Sampling.new(temperature: temperature, top_p: 0.95, top_k: 20)

  def decode(temperature, count, seed: 1, noise: 1.5, sharp: 1)
    prompt = [3, 5, 8]
    target = Target.new(prompt)
    out = []
    s, rng = sampling(temperature), Random.new(seed)
    anchor = s.sample(DraftTreeTest.row(prompt), rng)
    @drafter = Drafter.new(target, noise, sharp)
    Q::MuseDFlash.decode(target, @drafter, nil, anchor, count, 10_000, 16, s, rng, Random.new(9), 0.35) { |id| out << id }
    [out, target]
  end

  def greedy(count)
    tokens = [3, 5, 8]
    count.times { l = DraftTreeTest.logits(tokens); tokens << l.index(l.max) }
    tokens.drop(3)
  end

  def test_greedy_output_is_the_targets_own
    out, target = decode(0.0, 600)
    assert_equal greedy(600), out
    puts "T=0: #{(600.0/target.rounds).round(2)} tokens per round, #{target.branched} of #{target.rounds} rounds left the first path"
    assert_operator target.rounds, :<, 300
    assert_operator target.branched, :>, 20
  end

  # Where the drafter is sure, a round goes past the seven depths scored first.
  def test_a_sure_draft_takes_the_other_depths
    out, target = decode(0.0, 600, noise: 0.05, sharp: 20)
    assert_equal greedy(600), out
    puts "sure draft: #{(600.0/target.rounds).round(2)} tokens per round, #{@drafter.rests} of #{target.rounds} rounds took the other depths"
    assert_operator @drafter.rests.to_i, :>, 5
  end

  # The check itself: a token found in any row, not in a child, must show.
  def test_following_a_row_of_another_branch_is_caught
    broken(:follow, lambda do |rows, s, rng|
      path = [0]
      loop do
        id = s.sample(rows[path.last], rng)
        row = (path.last+1...ids.size).find { |i| ids[i] == id }
        return [path, id, s] unless row
        path << row
      end
    end) { refute_equal greedy(600), decode(0.0, 600).first }
  end

  # Each row's penalties apply to its own path's tokens, as in a chain of that path.
  def test_penalty_history_follows_the_path
    graph = Q::MuseGlimmer.allocate
    graph.instance_variable_set(:@penalty_input, 0)
    write = lambda do |history, ids, parents|
      arena = {}
      arena.define_singleton_method(:[]=) { |_at, _size, data| store(:rows, data.unpack('L<*').each_slice(Q::Sampling::HISTORY).to_a) }
      graph.write_penalty_history(arena, history, ids, parents)
      arena.fetch(:rows)
    end
    history = (100...164).to_a
    ids = [1, 2, 3, 4, 5, 2, 7, 1]
    parents = [nil, 0, 1, 2, 1, 0, 5, 4]
    paths = []
    ids.each_with_index { |id, i| paths << ((i.zero? ? [] : paths[parents[i]]) + [id]) }
    rows = write.(history, ids, parents)
    paths.each_with_index { |path, i| assert_equal write.(history, path, nil).last, rows[i] }
    refute_equal write.(history, ids, nil), rows
  end

  def test_the_tree_holds_the_likeliest_nodes
    random = Random.new(5)
    50.times do |k|
      # Seven depths, all fifteen at once, and the others on demand.
      depth = k%3 == 0 ? 7 : 15
      raw = depth.times.map { |d| (0...16).map { |i| (d*100+i).to_f }.pack('e*') + Array.new(256) { random.rand*8 }.pack('e*') }.join
      tree = k%3 == 2 ? D::Tree.new(7, raw.byteslice(0, 7*1088), 16) { raw.byteslice(7*1088..) } : D::Tree.new(7, raw, 16)
      p = lambda do |level, column|
        scores = raw.byteslice(level*1088+64*(1+column), 64).unpack('e*')
        weights = scores.map { |v| Math.exp(v/D::Tree::TEMPERATURE) }
        weights.map { |w| w/weights.sum }
      end
      # Every child of a node of the tree, by brute force: the best fifteen are its nodes.
      reach, level, column = [1.0], [0], [0]
      tree.ids.drop(1).each_with_index do |id, i|
        parent = tree.parents[i+1]
        assert_operator parent, :<=, i
        assert_equal level[parent], id/100
        reach << reach[parent]*p.(level[parent], column[parent])[id%100]
        level << level[parent]+1
        column << id%100
      end
      outside = (0...16).select { |i| level[i] < depth }.flat_map do |i|
        used = (1...16).select { |j| tree.parents[j] == i }.map { |j| column[j] }
        p.(level[i], column[i]).each_with_index.reject { |_, c| used.include?(c) }.map { |v, _| reach[i]*v }
      end
      assert_equal 16, tree.ids.size
      assert_operator reach.min, :>=, outside.max-1e-9
      assert_equal 16, tree.ids.each_index.map { |i| [tree.parents[i], tree.ids[i]] }.uniq.size
      # The first rows are one path, by best children.
      chain = tree.parents.each_cons(2).with_index.take_while { |_, i| tree.parents[i+1] == i }.size
      best = (1...16).select { |i| tree.parents[i].zero? }.max_by { |i| reach[i] }
      assert_equal 1, best
      assert_operator chain, :>=, 1
    end
  end

  def test_sampled_tokens_follow_the_target
    [0.7, 1.0].each { |t| assert_operator deviation(t, 40_000).abs, :<, 4 }
  end

  # The checks themselves: preferring the tree's own nodes, or reading another row, must show.
  def test_preferring_the_draft_is_caught
    broken(:follow, lambda do |rows, s, rng|
      path = [0]
      loop do
        target = s.target(rows[path.last])
        kids = (path.last+1...ids.size).select { |i| parents[i] == path.last && target[ids[i]] }
        row = kids.first if kids.any? && rng.rand < 0.1
        id = row ? ids[row] : s.sample(rows[path.last], rng)
        row ||= kids.find { |i| ids[i] == id }
        return [path, id, s] unless row
        path << row
      end
    end) { assert_operator deviation(0.7, 40_000), :>, 10 }
  end

  def broken(name, body)
    original = D::Tree.instance_method(name)
    D::Tree.define_method(name, &body)
    yield
  ensure
    D::Tree.define_method(name, original)
  end

  # Standard deviations between the first three committed tokens and the target's distribution of them.
  def deviation(temperature, n)
    s = sampling(temperature)
    prompt = [3, 5, 8]
    seen = Hash.new(0)
    rng = Random.new(1)
    # The lattice does not depend on what is sampled: reuse a few per history.
    drafts = Hash.new { |h, k| h[k] = Array.new(3) { new_lattice(k) } }
    n.times do |k|
      tokens = prompt.dup
      tokens << s.sample(cached_row(prompt), rng)
      while tokens.size < 7
        raw = drafts[tokens.last(3)][k%3]
        tree = D::Tree.new(tokens.last, raw, 16)
        paths = []
        tree.ids.each_with_index { |id, i| paths << (i.zero? ? tokens : paths[tree.parents[i]] + [id]) }
        path, id, = tree.follow(Lazy.new(paths, method(:cached_row)), s, rng)
        tokens.concat(tree.ids.values_at(*path.drop(1))) << id
      end
      seen[tokens[4, 3]] += 1
    end
    p = ->(history) { s.target(cached_row(history)) }
    expected = Hash.new(0.0)
    p.(prompt).each { |a, pa| p.(prompt+[a]).each { |b, pb| p.(prompt+[a, b]).each { |c, pc| p.(prompt+[a, b, c]).each { |d, pd| expected[[b, c, d]] += n*pa*pb*pc*pd } } } }
    assert_empty seen.keys-expected.keys
    big, small = expected.partition { |_, e| e >= 10 }
    chi = big.sum { |k, e| (seen[k]-e)**2/e }
    rest = small.sum(&:last)
    chi += (small.sum { |k, _| seen[k] }-rest)**2/rest if rest >= 10
    z = (chi-big.size)/Math.sqrt(2*big.size)
    puts "T=#{temperature}: chi2 #{chi.round(1)} for #{big.size} degrees, z #{z.round(2)}"
    z
  end

  Lazy = Struct.new(:paths, :make) { def [](i) = make.call(paths[i]) }
  def cached_row(history) = (@rows ||= {})[history.last(3)] ||= DraftTreeTest.row(history)
  def new_lattice(last) = Drafter.new(Struct.new(:tokens).new(last.first(2)), 1.5).scores(last.last, 7)
end
