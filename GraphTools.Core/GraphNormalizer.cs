namespace GraphTools.Core;

public static class GraphNormalizer
{
    public static void Normalize(FullGraph graph)
    {
        graph.Nodes = graph.Nodes
            .GroupBy(n => n.Id, StringComparer.Ordinal)
            .Select(group =>
            {
                // Keep the first declaration and legacy primary project; merge every owner.
                var node = group.First();
                node.Projects = group
                    .SelectMany(n => (n.Projects ?? Enumerable.Empty<string>()).Append(n.Project))
                    .Where(project => !string.IsNullOrEmpty(project))
                    .Distinct(StringComparer.Ordinal)
                    .OrderBy(project => project, StringComparer.Ordinal)
                    .ToList();
                return node;
            })
            .ToList();

        // Include location in the key so separate call sites remain separate edges.
        graph.Edges = graph.Edges
            .DistinctBy(e => (e.Type, e.SourceId, e.TargetId, e.FilePath, e.Line))
            .ToList();
    }
}