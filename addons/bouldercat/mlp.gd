class_name BcMlp
extends RefCounted
## A small neural network in plain GDScript: fully connected layers, read from JSON.
##
## Made for policies of up to a few thousand weights, for example what tools/bouldercat/train.py writes. It works in every
## export and needs no extension. For larger networks see docs/neural-networks.md.
##
## The file: {"activation": "tanh", "layers": [{"weights": [[...], ...], "bias": [...]}, ...]}, with one row of weights per
## output. The last layer has no activation.

var _layers: Array[Dictionary] = []
var _relu := false


## Returns null and reports an error when the file can't be used.
static func load_file(path: String) -> BcMlp:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not data is Dictionary or not data.get("layers") is Array:
		push_error("%s is not a network" % path)
		return null
	var network := BcMlp.new()
	network._relu = str(data.get("activation", "tanh")) == "relu"
	var inputs := -1
	for layer: Dictionary in data.layers:
		var weights := PackedFloat32Array()
		var bias := PackedFloat32Array(layer.bias as Array)
		for row: Array in layer.weights:
			if inputs >= 0 and row.size() != inputs or (layer.weights as Array).size() != bias.size():
				push_error("%s: the sizes of the layers don't match" % path)
				return null
			weights.append_array(PackedFloat32Array(row))
		network._layers.append({"weights": weights, "bias": bias})
		inputs = bias.size()
	return network


func run(input: PackedFloat32Array) -> PackedFloat32Array:
	var values := input
	for number in _layers.size():
		var weights: PackedFloat32Array = _layers[number].weights
		var bias: PackedFloat32Array = _layers[number].bias
		var width := values.size()
		if weights.size() != width * bias.size():
			push_error("The network expects %d inputs, got %d" % [weights.size() / maxi(1, bias.size()), width])
			return PackedFloat32Array()
		var output := PackedFloat32Array()
		output.resize(bias.size())
		for row in bias.size():
			var total := bias[row]
			for column in width:
				total += weights[row * width + column] * values[column]
			if number < _layers.size() - 1:
				total = maxf(total, 0.0) if _relu else tanh(total)
			output[row] = total
		values = output
	return values
