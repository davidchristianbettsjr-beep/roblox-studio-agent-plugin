--[[
	Builds an Instance with properties and children in one expression, so UI
	code reads like the tree it creates:

	    Create("Frame", { Size = UDim2.fromScale(1, 1) }, {
	        Create("UICorner", { CornerRadius = UDim.new(0, 8) }),
	    })

	Parent is applied last, after everything else is set up.
]]

return function(className: string, props: { [string]: any }?, children: { Instance }?): any
	local instance = Instance.new(className)
	local parent = nil
	for key, value in props or {} do
		if key == "Parent" then
			parent = value
		else
			(instance :: any)[key] = value
		end
	end
	for _, child in children or {} do
		child.Parent = instance
	end
	if parent then
		instance.Parent = parent
	end
	return instance
end
