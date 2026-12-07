namespace LinkedSources;

public static class SharedApi
{
    public static void Run()
    {
        SharedTarget.Hit();
        SharedTarget.Hit();
    }
}

public static class SharedTarget
{
    public static void Hit() { }
}