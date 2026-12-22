# OpenAI-compatible server around Citri's Qwen4 engine: its cache, template, tool parser and SSE.
require 'rack'
require 'rackup'
require 'citri/engine/qwen4/rx7900xtx'

class LocalQwen4 < Citri::Engine::Qwen4::RX7900XTX
  def properties = super.merge(engine: 'citri', draft: File.basename(@draft))

  # "none" turns thinking off. Citri accepts only tool_choice auto/none, so a forced
  # choice narrows the tool list, asks for a call and fails if the model writes prose.
  def prepare(request)
    data = request.data
    data = data.merge('reasoning_effort'=>'off') if data['reasoning_effort'] == 'none'
    choice = data['tool_choice']
    if request.chat && forced?(choice)
      tools = data['tools']
      raise ArgumentError, 'tool_choice requires tools' unless tools.is_a?(Array) && !tools.empty?
      if choice.is_a?(Hash)
        name = choice.dig('function','name')
        raise ArgumentError, 'expected a named function' unless choice['type'] == 'function' && name.is_a?(String)
        tools = tools.select { |t| t.dig('function','name') == name }
        raise ArgumentError, 'unknown tool name' if tools.empty?
      end
      messages = data['messages']
      raise ArgumentError, 'missing messages' unless messages.is_a?(Array) && !messages.empty?
      note = {'role'=>'user', 'content'=>'You must call one of the supplied tools now. Do not answer in prose.'}
      data = data.merge('tools'=>tools, 'tool_choice'=>'auto', 'messages'=>[*messages, note])
    end
    super(request.dup.tap { |r| r.data = data })
  end

  def complete(prepared, request, limit, timings, &emit)
    return super unless request.chat && forced?(request.data['tool_choice'])
    result = super(prepared, request, limit, timings) { |field,value| emit.call(field,value) if field == :tool_calls }
    raise ArgumentError, 'model did not complete the required tool call' unless result.first == 'tool_calls'
    result
  end

  private

  def forced?(choice) = choice == 'required' || choice.is_a?(Hash)
end

port = Integer(ENV.fetch('PORT'))
abort 'expected an unprivileged port' unless (1024..65535).cover?(port)
# One sampler shape (no presence penalty) in and out of thinking: a change rebuilds the GPU graph, about 7 s.
engine = LocalQwen4.new(model: ARGV.fetch(0), draft: ARGV.fetch(1), vision: false, model_id: 'qwen4-sc117',
                        context_size: Integer(ENV.fetch('CTX', '450560')), presence_penalty: 0.0,
                        cache_storage: :ram, cache_size: Integer(ENV.fetch('CACHE_MIB', '8192')))
begin
  Rackup::Handler::WEBrick.run(engine, Host: '127.0.0.1', Port: port, AccessLog: [], MaxClients: 8) do |server|
    %w[TERM INT].each { |sig| trap(sig) { server.shutdown } }
  end
ensure
  engine.close
end
