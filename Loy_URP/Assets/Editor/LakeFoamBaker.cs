using UnityEditor;
using UnityEngine;
using System.IO;

// SmallOutDoor only. Rebuild after editing the bank, moving rocks or changing water level.
public static class LakeFoamBaker
{
    const int N = 1024;
    const string Folder = "Assets/Aley_Scene/SmallOutdoor/Riviera/Lakeside/";

    [MenuItem("Tools/Loy/Rebuild Lake Foam")]
    public static void Bake()
    {
        var pond = GameObject.Find("PondWater");
        var bank = GameObject.Find("Lakeside");
        var terrain = GameObject.Find("Terrain_Site")?.GetComponent<Terrain>();
        var mat = AssetDatabase.LoadAssetAtPath<Material>(Folder + "LakeWater.mat");
        if (!pond || !terrain || !bank || !mat || pond.GetComponent<Renderer>().sharedMaterial != mat)
            throw new System.InvalidOperationException("Open SmallOutDoor with LakeWater assigned.");

        Bounds bounds = pond.GetComponent<Renderer>().bounds;
        float step = (Mathf.Max(bounds.size.x, bounds.size.z) + 2) / N;
        Vector3 origin = bounds.center - new Vector3(1, 0, 1) * (N * step * .5f);
        var data = terrain.terrainData;
        Vector3 offset = origin - terrain.transform.position;
        var heights = data.GetInterpolatedHeights((offset.x + step/2) / data.size.x,
            (offset.z + step/2) / data.size.z, N, N, step/data.size.x, step/data.size.z);
        var d = new float[N*N];
        for (int y=0; y<N; y++)
        for (int x=0; x<N; x++)
            d[y*N+x] = heights[y,x] >= offset.y ? 0 : 4;

        // Rasterize triangle cross-sections, including meshes with no collider.
        foreach (var filter in bank.GetComponentsInChildren<MeshFilter>())
        {
            Bounds b = filter.GetComponent<Renderer>().bounds;
            if (b.min.y > origin.y || b.max.y < origin.y) continue;
            var vertices = filter.sharedMesh.vertices;
            var indices = filter.sharedMesh.triangles;
            var world = filter.transform.localToWorldMatrix;
            for (int i=0; i<vertices.Length; i++)
                vertices[i] = (world.MultiplyPoint3x4(vertices[i]) - origin) / step;
            for (int i=0; i<indices.Length; i+=3)
            {
                Vector3 a=vertices[indices[i]], b1=vertices[indices[i+1]], c=vertices[indices[i+2]];
                bool sa=a.y>=0, sb=b1.y>=0, sc=c.y>=0;
                if (sa==sb && sb==sc) continue;
                if (sa==sb) (a,c)=(c,a);
                else if (sa==sc) (a,b1)=(b1,a);
                Vector3 p=Vector3.Lerp(a,b1,a.y/(a.y-b1.y)), q=Vector3.Lerp(a,c,a.y/(a.y-c.y));
                int count = Mathf.CeilToInt(Vector3.Distance(p,q)*2)+1;
                for (int j=0; j<=count; j++)
                {
                    Vector3 v=Vector3.Lerp(p,q,(float)j/count);
                    int x=Mathf.FloorToInt(v.x), y=Mathf.FloorToInt(v.z);
                    if ((uint)x<N && (uint)y<N) d[y*N+x]=0;
                }
            }
        }
        // Two-pass chamfer transform, clamped at four metres.
        for (int sign=1; sign>=-1; sign-=2)
        for (int row=1; row<N-1; row++)
        for (int col=1; col<N-1; col++)
        {
            int i = sign>0 ? row*N+col : N*N-1-(row*N+col);
            int prev=i-sign*N;
            float axial=Mathf.Min(d[prev],d[i-sign])+step;
            float diag=Mathf.Min(d[prev-1],d[prev+1])+step*1.414214f;
            d[i]=Mathf.Min(d[i],Mathf.Min(axial,diag));
        }
        var pixels = new Color32[d.Length];
        for (int i=0; i<d.Length; i++)
        {
            byte value=(byte)Mathf.RoundToInt(d[i]*63.75f);
            pixels[i]=new Color32(value,value,value,255);
        }
        var map=Save("ShoreDistance", N, pixels, false);
        var pattern=Save("FoamCells", 512, Cells(), true);
        mat.SetTexture("_ShoreMap",map);
        mat.SetTexture("_FoamPattern",pattern);
        mat.SetVector("_ShoreRect",new Vector4(origin.x,origin.z,1/(N*step),1/(N*step)));
        mat.SetFloat("_LakeFoam",1);
        mat.EnableKeyword("_LAKE_FOAM");
        EditorUtility.SetDirty(mat);
        AssetDatabase.SaveAssetIfDirty(mat);
    }

    static Texture2D Save(string name, int size, Color32[] pixels, bool repeat)
    {
        var tex=new Texture2D(size,size,TextureFormat.RGB24,false,true);
        tex.SetPixels32(pixels);
        tex.Apply();
        string path=Folder+name+".png";
        File.WriteAllBytes(path,tex.EncodeToPNG());
        Object.DestroyImmediate(tex);
        AssetDatabase.ImportAsset(path,ImportAssetOptions.ForceSynchronousImport);
        var importer=(TextureImporter)AssetImporter.GetAtPath(path);
        importer.sRGBTexture=false;
        importer.wrapMode=repeat ? TextureWrapMode.Repeat : TextureWrapMode.Clamp;
        importer.mipmapEnabled=repeat;
        importer.textureCompression=TextureImporterCompression.Uncompressed;
        importer.SaveAndReimport();
        return AssetDatabase.LoadAssetAtPath<Texture2D>(path);
    }

    static Color32[] Cells()
    {
        const int size=512, grid=32;
        var result=new Color32[size*size];
        var rng=new System.Random(912);
        var seeds=new Vector2[grid*grid];
        for (int i=0;i<seeds.Length;i++)
            seeds[i]=new Vector2((float)rng.NextDouble(),(float)rng.NextDouble());
        for (int y=0;y<size;y++)
        for (int x=0;x<size;x++)
        {
            float u=x/(float)size, v=y/(float)size;
            float noise=0;
            for (int f=4;f<=64;f*=2)
            {
                float a=u*f,b=v*f;
                float lo=Mathf.Lerp(Mathf.PerlinNoise(a,b),Mathf.PerlinNoise(a-f,b),u);
                float hi=Mathf.Lerp(Mathf.PerlinNoise(a,b-f),Mathf.PerlinNoise(a-f,b-f),u);
                noise+=(Mathf.Lerp(lo,hi,v)-.5f)*4/f;
            }
            float px=u*grid+noise*.65f,pz=v*grid+noise*.42f;
            int cx=Mathf.FloorToInt(px),cz=Mathf.FloorToInt(pz);
            float first=10,second=10;
            for (int j=cz-1;j<=cz+1;j++)
            for (int i=cx-1;i<=cx+1;i++)
            {
                var seed=seeds[((j+grid)%grid)*grid+(i+grid)%grid];
                float r=new Vector2(px-i-seed.x,pz-j-seed.y).sqrMagnitude;
                if(r<first){second=first;first=r;}
                else second=Mathf.Min(second,r);
            }
            float edge=Mathf.Sqrt(second)-Mathf.Sqrt(first);
            result[y*size+x]=new Color(Mathf.Clamp01(.5f+noise),Mathf.Clamp01(1-edge*5),
                Mathf.Clamp01(1-first*16));
        }
        return result;
    }
}
