class_name BucketDef extends ToolDef
## A tool that carries fluid. What a bucket holds lives on its InvFile (fluid_id, fluid_amount).

@export_range(1, 255) var capacity := 8 ## Units it holds when full. 8 = one full water block.
@export_range(1, 512) var search_limit := 32 ## Most fluid cells drained to fill it once the first runs out.
