# ruby -Ibuild/engine/lib -Ibuild/core block_window_test.rb
require 'minitest/autorun'
require 'citri/engine/museglimmer15/rx7900xtx/muse_drafter'
require 'citri/engine/museglimmer15/rx7900xtx/dflash2'

# Speculation with the block window must leave the target distribution alone.
class BlockWindowTest < Minitest::Test
  Q = Citri::Engine::MuseGlimmer15::RX7900XTX
  VOCAB = 16

  # A first-order "language": the next token's logits depend on the previous token.
  def setup
    noise = Random.new(7)
    # After an even token the next one is nearly certain, after an odd one it is open.
    @target = Array.new(VOCAB) { |k| Array.new(VOCAB) { (k.even? ? 9 : 1.2) * noise.rand } }
    @draft = @target.map { |row| row.map { |v| v + 0.8 * (noise.rand - 0.5) } }
  end

  def row(previous)
    order = @target[previous].each_index.sort_by { |i| -@target[previous][i] }
    order.flat_map { |i| [i, @target[previous][i]] }.pack('L<e' * VOCAB)
  end

  def handle
    draft = @draft
    Object.new.tap do |h|
      h.define_singleton_method(:lattice) do |_pos, anchor, size|
        size.times.map do |i|
          rows = Array.new(16) { |k| draft[k] }
          rows[0] = draft[anchor] if i.zero?
          (0...16).map(&:to_f).pack('e16') + rows.map { |r| r.pack('e16') }.join
        end.join
      end
    end
  end

  def test_three_committed_tokens_follow_the_target
    assert_operator deviation(150_000).abs, :<, 4
  end

  # The check itself: keeping a proposal because of its own value must show.
  def test_a_rule_that_peeks_at_the_proposal_is_caught
    peek = ->(proposals) { proposals.take_while { |id, _| id.even? } }
    assert_operator deviation(40_000, &peek), :>, 10
  end

  # Standard deviations between the committed tokens and the target.
  def deviation(n, &filter)
    sampling = Q::Sampling.new(temperature: 0.7, top_p: 0.95, top_k: 16)
    rng, draft_rng = Random.new(1), Random.new(2)
    window = Q::DFlash2::BlockWindow.new(false)
    seen = Hash.new(0)
    lengths = Hash.new(0)
    n.times do
      out = [3]
      while out.size < 4
        proposals = Q::DFlash2.propose_block(handle, 0, out.last, window, sampling, draft_rng)
        proposals = filter.call(proposals) if filter
        lengths[proposals.size] += 1
        rows = [out.last, *proposals.map(&:first)].map { |id| row(id) }
        good, id, = Q::DFlash2.accept(proposals, rows, sampling, rng)
        # Synthetic costs that make the window use many lengths.
        window.observe(good, 0.007 + 0.00002 * proposals.size)
        out.concat(proposals.first(good).map(&:first) << id)
      end
      seen[out[1, 3]] += 1
    end
    p = (0...VOCAB).map { |k| sampling.target(row(k)) }
    chi = degrees = other = other_mass = 0.0
    p[3].each do |a, pa|
      p[a].each do |b, pb|
        p[b].each do |c, pc|
          expected = n * pa * pb * pc
          if expected >= 10
            chi += (seen[[a, b, c]] - expected)**2 / expected
            degrees += 1
          else
            other += seen[[a, b, c]]
            other_mass += expected
          end
        end
      end
    end
    chi += (other - other_mass)**2 / other_mass
    assert_equal n, seen.values.sum
    assert_equal 0, seen.keys.count { |a, b, c| !p[3][a] || !p[a][b] || !p[b][c] }
    z = (chi - degrees) / Math.sqrt(2 * degrees)
    puts "lengths #{lengths.sort.to_h}, chi2 #{chi.round(1)} for #{degrees.to_i} degrees, z #{z.round(2)}"
    assert_operator lengths.size, :>=, 4
    z
  end
end
