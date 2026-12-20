# API only: use Citri's own cache, template, tool parser and SSE implementation.
require 'rack'
require 'rackup'
require 'citri/engine/museglimmer15/rx7900xtx'

class LocalGlimmer < Citri::Engine::MuseGlimmer15::RX7900XTX
  def properties
    super.merge(engine: 'citri', draft: File.basename(@draft), prefill_batch: MuseGlimmer::RING_SLACK,
                kv: {sliding: 'bf16-as-f16', full: 'asymmetric-q4'})
  end

  def call(env)
    path = env['PATH_INFO']
    return super unless %w[/tokenize /apply-template].include?(path)
    return openai_error(405, 'Use POST') unless env['REQUEST_METHOD'] == 'POST'
    data = JSON.parse(env.fetch('rack.input').read)
    raise ArgumentError, 'expected a JSON object' unless data.is_a?(Hash)
    if path == '/tokenize'
      text = data['content']
      raise ArgumentError, 'expected text content' unless text.is_a?(String)
      result = {tokens: Vocab.tokens(@vocab, text, data.fetch('parse_special',true), data.fetch('add_special',false))}
    else
      req = Citri::OpenAI::Request.new(chat: true, data: data, sampling: {})
      prompt = prepare(req).conversation.prompt.b.delete(Chat::OPEN).delete(Chat::CLOSE)
      result = {prompt: prompt.force_encoding('UTF-8')}
    end
    [200, {'content-type'=>'application/json'}, [JSON.generate(result)]]
  rescue ArgumentError, JSON::ParserError => e
    openai_error(400, e.message)
  end

  # Citri upstream accepts only auto/none. Restrict its tool list for a
  # forced choice and require a parsed call rather than returning bare text.
  def prepare(request)
    data = request.data
    choice = data['tool_choice']
    return super unless request.chat && (choice == 'required' || choice.is_a?(Hash))
    tools = data['tools']
    raise ArgumentError, 'tool_choice requires tools' unless tools.is_a?(Array) && !tools.empty?
    if choice.is_a?(Hash)
      name = choice.dig('function','name')
      raise ArgumentError, 'expected a named function' unless choice['type']=='function' && name.is_a?(String)
      tools = tools.select { |t| t.dig('function','name') == name }
      raise ArgumentError, 'unknown tool name' if tools.empty?
    end
    messages = data['messages']
    raise ArgumentError, 'missing messages' unless messages.is_a?(Array) && !messages.empty?
    required = {'role'=>'developer', 'content'=>'You must invoke one of the supplied tools in this turn. Do not answer in prose.'}
    super(request.dup.tap { |r| r.data = data.merge('tools'=>tools, 'tool_choice'=>'auto', 'messages'=>[required,*messages]) })
  end

  def complete(prepared, request, limit, timings, &emit)
    choice = request.data['tool_choice']
    return super unless request.chat && (choice == 'required' || choice.is_a?(Hash))
    result = super(prepared, request, limit, timings) { |field,value| emit.call(field,value) if field == :tool_calls }
    raise ArgumentError, 'model did not complete the required tool call' unless result.first == 'tool_calls'
    result
  end
end

port = Integer(ENV.fetch('PORT'))
abort 'expected an unprivileged port' unless (1024..65535).cover?(port)
engine = LocalGlimmer.new(model: ARGV.fetch(0), draft: ARGV.fetch(1), vision: false,
                          model_id: 'muse-glimmer-1.5-30b', context_size: 500000,
                          reasoning: 'low', temperature: 0.0, cache_storage: :ram, cache_size: 4096)
begin
  Rackup::Handler::WEBrick.run(engine, Host: '127.0.0.1', Port: port, AccessLog: [], MaxClients: 8) do |server|
    %w[TERM INT].each { |sig| trap(sig) { server.shutdown } }
  end
ensure
  engine.close
end
